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
        if engine == nil {
            engine = AccountSyncEngine(storage: storage, owner: self)
            engine?.start()
        }
        engine?.schedulePending()
        if pull { self.pull() }
    }

    func stop() {
        engine?.cancel()
        engine = nil
    }

    func pull() {
        engine?.pull()
    }

    func pushAll() {
        var pending: [AccountRecord] = []
        for var account in storage.accounts() where !account.needsSync {
            account.needsSync = true
            pending.append(account)
        }
        try? storage.upsert(pending)
        engine?.schedulePending()
    }

    func deleteRemoteData() async throws {
        stop()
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
        schedulePending()
    }

    func cancel() {
        Task { await engine?.cancelOperations() }
        engine = nil
    }

    func pull() {
        Task { try? await engine?.fetchChanges() }
    }

    func schedulePending() {
        guard let engine else { return }
        let ids = MainActor.assumeIsolated { storage.accounts().filter(\.needsSync).map { AccountCloudRecord.recordID($0.id) } }
        guard !ids.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: ids.map { .saveRecord($0) })
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            saveState(update.stateSerialization)
        case .fetchedRecordZoneChanges(let changes):
            await apply(changes)
        case .sentRecordZoneChanges(let sent):
            await apply(sent)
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
            guard let account = storage.account(id: recordID.recordName), account.needsSync else { return nil }
            return AccountCloudRecord.makeRecord(account)
        }
    }

    private func apply(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) async {
        let modifications = changes.modifications.map(\.record)
        let deletions = changes.deletions.map(\.recordID)
        await MainActor.run {
            var incoming: [AccountRecord] = []
            for record in modifications where record.recordType == AccountCloudRecord.recordType {
                let remote = AccountCloudRecord.decode(record)
                if let local = storage.account(id: remote.id), local.modifiedAt > remote.modifiedAt {
                    continue
                }
                incoming.append(remote)
            }
            for id in deletions where id.zoneID == AccountCloudRecord.zoneID {
                if var local = storage.account(id: id.recordName) {
                    local.isDeleted = true
                    local.accountData = Data()
                    local.iv = Data()
                    local.needsSync = false
                    local.modifiedAt = max(local.modifiedAt, Date())
                    incoming.append(local)
                }
            }
            try? storage.upsert(incoming)
        }
    }

    private func apply(_ sent: CKSyncEngine.Event.SentRecordZoneChanges) async {
        await MainActor.run {
            var updates: [AccountRecord] = []
            for record in sent.savedRecords {
                guard var local = storage.account(id: record.recordID.recordName) else { continue }
                local.systemFields = AccountCloudRecord.encodeSystemFields(record)
                local.needsSync = false
                updates.append(local)
            }
            for failure in sent.failedRecordSaves {
                resolve(failure, into: &updates)
            }
            try? storage.upsert(updates)
            if sent.failedRecordSaves.isEmpty == false {
                owner?.noteSyncFailure(String(localized: "Could not update iCloud. Sync was not changed."))
            }
        }
    }

    private func resolve(_ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave, into updates: inout [AccountRecord]) {
        let error = failure.error
        guard error.code == .serverRecordChanged, let server = error.serverRecord else { return }
        let remote = AccountCloudRecord.decode(server)
        guard var local = MainActor.assumeIsolated({ storage.account(id: remote.id) }) else {
            updates.append(remote)
            return
        }
        if local.modifiedAt > remote.modifiedAt {
            local.systemFields = remote.systemFields
            local.needsSync = true
            updates.append(local)
            engine?.state.add(pendingRecordZoneChanges: [.saveRecord(failure.record.recordID)])
        } else {
            updates.append(remote)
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
