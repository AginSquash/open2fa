import Foundation
import CloudKit

/// The only owner of `CKSyncEngine`. Records stay in IceCream's zone and type so older apps can read them.
@MainActor
@Observable
final class SyncCoordinator {
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var accountStatus: CKAccountStatus?

    private let storage: VaultStore
    private let cloud: any CloudGateway
    private var engine: AccountSyncEngine?
    private let syncingEnabled: Bool

    init(storage: VaultStore, cloud: any CloudGateway = LiveCloudGateway(), syncingEnabled: Bool = true) {
        self.storage = storage
        self.cloud = cloud
        self.syncingEnabled = syncingEnabled
    }

    func startIfEnabled() {
        guard syncingEnabled, UserDefaultsService.get(key: .cloudSync) else { return }
        start(pull: true)
    }

    func start(pull: Bool) {
        guard syncingEnabled else { return }
        do {
            _ = try storage.vaultHeader()
            let pending = try storage.accounts().filter(\.needsSync)
            if engine == nil {
                engine = AccountSyncEngine(storage: storage, owner: self)
                engine?.start()
            }
            engine?.schedule(pending)
            if pull { self.pull() }
        } catch {
            storeFailed()
        }
    }

    func stop() {
        engine?.cancel()
        engine = nil
    }

    func pull() {
        engine?.pull()
    }

    func pushAll() {
        do {
            var records = try storage.accounts()
            let changed = records.indices.filter { !records[$0].needsSync }
            for index in changed { records[index].needsSync = true }
            try storage.upsert(changed.map { records[$0] })
            engine?.schedule(records)
        } catch {
            storeFailed()
        }
    }

    fileprivate func storeFailed() {
        stop()
        noteSyncFailure(VaultUnlockError.needsRecovery.userFacingMessage)
    }

    func deleteRemoteData() async throws {
        stop()
        _ = try storage.vaultHeader()
        _ = try storage.accounts()
        try await cloud.deleteAllAccounts()
        try await cloud.deleteAllVaultMetadata()
    }

    func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let dict = userInfo as? [String: NSObject],
              let notification = CKNotification(fromRemoteNotificationDictionary: dict) else { return false }
        let id = notification.subscriptionID
        let known = id == nil || id == "private_changes" || id == engine?.subscriptionID
        guard known else { return false }
        pull()
        return true
    }

    func refreshAccountStatus() async {
        accountStatus = try? await cloud.checkAccountStatus()
    }

    fileprivate func noteSyncSuccess() {
        lastSync = Date()
        lastError = nil
        UserDefaultsService.set(lastSync, for: .lastCloudSync)
    }

    fileprivate func noteSyncFailure(_ message: String) {
        lastError = message
    }
}

enum SyncMerge {
    /// fetchedRecordZoneChanges: which rows to write locally.
    static func incoming(remote: [AccountRecord], deletedIDs: [String],
                         local: (String) throws -> AccountRecord?, now: Date) rethrows -> [AccountRecord] {
        var incoming: [AccountRecord] = []
        for remote in remote {
            if let local = try local(remote.id), local.modifiedAt > remote.modifiedAt { continue }
            incoming.append(remote)
        }
        for id in deletedIDs {
            if var row = try local(id) {
                row.isDeleted = true
                row.accountData = Data()
                row.iv = Data()
                row.needsSync = false
                row.modifiedAt = max(row.modifiedAt, now)
                incoming.append(row)
            }
        }
        return incoming
    }

    /// sentRecordZoneChanges, successful saves: system fields plus needsSync = false.
    static func saved(_ saved: [(id: String, systemFields: Data)], local: (String) throws -> AccountRecord?) rethrows -> [AccountRecord] {
        var updates: [AccountRecord] = []
        for item in saved {
            guard var row = try local(item.id) else { continue }
            row.systemFields = item.systemFields
            row.needsSync = false
            updates.append(row)
        }
        return updates
    }

    enum Conflict: Equatable {
        case keepLocal(AccountRecord)
        case takeRemote(AccountRecord)
    }

    /// serverRecordChanged.
    static func resolve(local: AccountRecord?, remote: AccountRecord) -> Conflict {
        guard var local else { return .takeRemote(remote) }
        if local.modifiedAt > remote.modifiedAt {
            local.systemFields = remote.systemFields
            local.needsSync = true
            return .keepLocal(local)
        }
        return .takeRemote(remote)
    }
}

/// CloudKit calls the delegate off the main actor. Store access hops back.
private final class AccountSyncEngine: NSObject, CKSyncEngineDelegate, @unchecked Sendable {
    private nonisolated(unsafe) let storage: VaultStore
    private nonisolated(unsafe) weak var owner: SyncCoordinator?
    private var engine: CKSyncEngine?
    private let stateURL: URL

    static let legacySubscriptionID = "private_changes"
    var subscriptionID: String { Self.legacySubscriptionID }

    init(storage: VaultStore, owner: SyncCoordinator) {
        self.storage = storage
        self.owner = owner
        let folder = VaultStore.storeURL().deletingLastPathComponent()
        stateURL = folder.appendingPathComponent("cksync-state.json")
        super.init()
    }

    func start() {
        var configuration = CKSyncEngine.Configuration(
            database: CKContainer.default().privateCloudDatabase,
            stateSerialization: loadState(),
            delegate: self
        )
        configuration.automaticallySync = true
        configuration.subscriptionID = Self.legacySubscriptionID
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: AccountCloudRecord.zoneID))])
    }

    func cancel() {
        let running = engine
        engine = nil
        Task { await running?.cancelOperations() }
    }

    func pull() {
        Task { try? await engine?.fetchChanges() }
    }

    func schedule(_ pending: [AccountRecord]) {
        guard let engine else { return }
        let ids = pending.map { AccountCloudRecord.recordID($0.id) }
        guard !ids.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: ids.map { .saveRecord($0) })
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard engine === syncEngine else { return }
        switch event {
        case .stateUpdate(let update):
            saveState(update.stateSerialization)
        case .fetchedRecordZoneChanges(let changes):
            do { try await apply(changes) } catch { await owner?.storeFailed() }
        case .sentRecordZoneChanges(let sent):
            do { try await apply(sent) } catch { await owner?.storeFailed() }
        case .didFetchChanges, .didSendChanges:
            await owner?.noteSyncSuccess()
        case .didFetchRecordZoneChanges(let fetched):
            if let error = fetched.error {
                await owner?.noteSyncFailure(error.localizedDescription)
            }
        case .accountChange:
            await owner?.refreshAccountStatus()
        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { change in
            guard case .saveRecord(let id) = change else { return false }
            return id.zoneID == AccountCloudRecord.zoneID
        }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            await self.record(for: recordID)
        }
    }

    private func record(for recordID: CKRecord.ID) async -> CKRecord? {
        await MainActor.run {
            do {
                guard let account = try storage.account(id: recordID.recordName), account.needsSync else { return nil }
                return AccountCloudRecord.makeRecord(account)
            } catch {
                owner?.storeFailed()
                return nil
            }
        }
    }

    private func apply(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) async throws {
        let modifications = changes.modifications.map(\.record)
        let deletions = changes.deletions.map(\.recordID)
        try await MainActor.run {
            let remote = modifications
                .filter { $0.recordType == AccountCloudRecord.recordType }
                .map(AccountCloudRecord.decode)
            let deletedIDs = deletions
                .filter { $0.zoneID == AccountCloudRecord.zoneID }
                .map(\.recordName)
            let incoming = try SyncMerge.incoming(remote: remote, deletedIDs: deletedIDs, local: { try storage.account(id: $0) }, now: Date())
            try storage.upsert(incoming)
        }
    }

    private func apply(_ sent: CKSyncEngine.Event.SentRecordZoneChanges) async throws {
        try await MainActor.run {
            let saved = sent.savedRecords.map { (id: $0.recordID.recordName, systemFields: AccountCloudRecord.encodeSystemFields($0)) }
            var updates = try SyncMerge.saved(saved, local: { try storage.account(id: $0) })
            for failure in sent.failedRecordSaves {
                try resolve(failure, into: &updates)
            }
            try storage.upsert(updates)
            if sent.failedRecordSaves.isEmpty == false {
                owner?.noteSyncFailure(String(localized: "Could not update iCloud. Sync was not changed."))
            }
        }
    }

    private func resolve(_ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave, into updates: inout [AccountRecord]) throws {
        let error = failure.error
        guard error.code == .serverRecordChanged, let server = error.serverRecord else { return }
        let remote = AccountCloudRecord.decode(server)
        let local = try MainActor.assumeIsolated { try storage.account(id: remote.id) }
        switch SyncMerge.resolve(local: local, remote: remote) {
        case .keepLocal(let kept):
            updates.append(kept)
            engine?.state.add(pendingRecordZoneChanges: [.saveRecord(failure.record.recordID)])
        case .takeRemote(let taken):
            updates.append(taken)
        }
    }

    private func loadState() -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: stateURL.path
        )
    }
}
