import Foundation
import CloudKit
import Combine

/// The only owner of `CKSyncEngine`. Records stay in IceCream's zone and type so older apps can read them.
@MainActor
@Observable
final class SyncCoordinator {
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var accountStatus: CKAccountStatus?

    let connection: CloudConnection
    private var accountObserver: AnyCancellable?
    private var generation: UInt64 = 0
    private let storage: VaultStore
    private let cloud: any CloudGateway
    private var engine: AccountSyncEngine?
    private let syncingEnabled: Bool

    init(storage: VaultStore, cloud: any CloudGateway = LiveCloudGateway(), syncingEnabled: Bool = true) {
        self.storage = storage
        self.cloud = cloud
        self.connection = CloudConnection(storage: storage, cloud: cloud)
        self.syncingEnabled = syncingEnabled
        if syncingEnabled {
            accountObserver = NotificationCenter.default.publisher(for: .CKAccountChanged)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.accountDidChange() }
        }
    }

    func startIfEnabled() {
        guard syncingEnabled, UserDefaultsService.get(key: .cloudSync) else { return }
        Task { await startVerified(pull: true) }
    }

    /// The saved preference is insufficient to start CloudKit after an upgrade or account change.
    func startVerified(pull: Bool) async {
        let expected = generation
        do {
            guard let binding = try await connection.verifiedBinding(), generation == expected else { return }
            guard syncingEnabled else { return }
            let pending = try storage.accounts().filter(\.needsSync)
            if let engine, engine.binding != binding { stop() }
            if engine == nil {
                let next = AccountSyncEngine(storage: storage, owner: self, binding: binding)
                engine = next
                next.start()
            }
            engine?.schedule(pending)
            if pull { engine?.pull() }
        } catch {
            if generation == expected {
                stop()
                noteSyncFailure(error.localizedDescription)
            }
        }
    }

    func stop() {
        generation &+= 1
        engine?.cancel()
        engine = nil
    }

    func accountDidChange() {
        stop()
        connection.invalidate()
        UserDefaultsService.set(false, forKey: .cloudSync)
        accountStatus = nil
    }

    /// Check again at the delegate boundary. Background delivery can outlive an account switch.
    fileprivate func allowsExchange(from candidate: AccountSyncEngine) async -> Bool {
        guard engine === candidate else { return false }
        do {
            let binding = try await connection.verifiedBinding()
            guard engine === candidate else { return false }
            guard binding == candidate.binding else {
                stop()
                return false
            }
            return true
        } catch {
            if engine === candidate { stop(); noteSyncFailure(error.localizedDescription) }
            return false
        }
    }

    func pull() {
        if let engine { engine.pull() } else { startIfEnabled() }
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

    func connectionFailed(_ error: Error) {
        stop()
        noteSyncFailure((error as? VaultUnlockError)?.userFacingMessage ?? error.localizedDescription)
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
@MainActor
private final class AccountSyncEngine: NSObject, CKSyncEngineDelegate {
    private let storage: VaultStore
    private weak var owner: SyncCoordinator?
    let binding: CloudBinding
    private var engine: CKSyncEngine?
    private let stateURL: URL

    static let legacySubscriptionID = "private_changes"
    var subscriptionID: String { Self.legacySubscriptionID }

    init(storage: VaultStore, owner: SyncCoordinator, binding: CloudBinding) {
        self.binding = binding
        self.storage = storage
        self.owner = owner
        let folder = VaultStore.storeURL().deletingLastPathComponent()
        stateURL = folder.appendingPathComponent("cksync-\(binding.stateIdentifier).json")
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
            guard await owner?.allowsExchange(from: self) == true else { return }
            do { try apply(changes) } catch { owner?.storeFailed() }
        case .sentRecordZoneChanges(let sent):
            guard await owner?.allowsExchange(from: self) == true else { return }
            do { try apply(sent) } catch { owner?.storeFailed() }
        case .didFetchChanges, .didSendChanges:
            owner?.noteSyncSuccess()
        case .didFetchRecordZoneChanges(let fetched):
            if let error = fetched.error {
                owner?.noteSyncFailure(error.localizedDescription)
            }
        case .accountChange(let change):
            if case .signIn(let user) = change.changeType, user.recordName == binding.accountID { break }
            owner?.accountDidChange()
        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard engine === syncEngine, await owner?.allowsExchange(from: self) == true else { return nil }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { change in
            guard case .saveRecord(let id) = change else { return false }
            return id.zoneID == AccountCloudRecord.zoneID
        }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            await self.record(for: recordID)
        }
    }

    private func record(for recordID: CKRecord.ID) -> CKRecord? {
        guard engine != nil else { return nil }
        do {
            guard let account = try storage.account(id: recordID.recordName), account.needsSync else { return nil }
            return AccountCloudRecord.makeRecord(account)
        } catch {
            owner?.storeFailed()
            return nil
        }
    }

    private func apply(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) throws {
        let remote = changes.modifications.map(\.record)
            .filter { $0.recordType == AccountCloudRecord.recordType }
            .map(AccountCloudRecord.decode)
        let deletedIDs = changes.deletions.map(\.recordID)
            .filter { $0.zoneID == AccountCloudRecord.zoneID }
            .map(\.recordName)
        let incoming = try SyncMerge.incoming(remote: remote, deletedIDs: deletedIDs, local: { try storage.account(id: $0) }, now: Date())
        try storage.upsert(incoming)
    }

    private func apply(_ sent: CKSyncEngine.Event.SentRecordZoneChanges) throws {
        let saved = sent.savedRecords.map { (id: $0.recordID.recordName, systemFields: AccountCloudRecord.encodeSystemFields($0)) }
        var updates = try SyncMerge.saved(saved, local: { try storage.account(id: $0) })
        for failure in sent.failedRecordSaves {
            try resolve(failure, into: &updates)
        }
        try storage.upsert(updates)
        if !sent.failedRecordSaves.isEmpty {
            owner?.noteSyncFailure(String(localized: "Could not update iCloud. Sync was not changed."))
        }
    }

    private func resolve(_ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave, into updates: inout [AccountRecord]) throws {
        guard failure.error.code == .serverRecordChanged, let server = failure.error.serverRecord else { return }
        let remote = AccountCloudRecord.decode(server)
        switch SyncMerge.resolve(local: try storage.account(id: remote.id), remote: remote) {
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
