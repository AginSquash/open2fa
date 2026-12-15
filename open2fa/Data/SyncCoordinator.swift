import Foundation
import CloudKit
import Combine
import UIKit

/// The only owner of `CKSyncEngine`. Records stay in IceCream's zone and type so older apps can read them.
@MainActor
@Observable
final class SyncCoordinator {
    private(set) var verified: CloudBinding?
    private(set) var pendingCount = 0
    private var verification = UUID()
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var accountStatus: CKAccountStatus?

    let connection: CloudConnection
    let inbox: CloudInbox
    @ObservationIgnored lazy var replacement = CloudReplacementService(storage: storage, cloud: cloud, sync: self)
    @ObservationIgnored var openSession: () -> VaultSession? = { nil }
    private var changeObserver: AnyCancellable?
    private var cancellation: Task<Void, Never>?
    private var accountObserver: AnyCancellable?
    private let storage: VaultStore
    fileprivate let cloud: any CloudGateway
    private var engine: AccountSyncEngine?
    private let syncingEnabled: Bool

    init(storage: VaultStore, cloud: any CloudGateway = LiveCloudGateway(), syncingEnabled: Bool = true) {
        self.storage = storage
        self.cloud = cloud
        self.inbox = CloudInbox(storage: storage)
        self.connection = CloudConnection(storage: storage, cloud: cloud)
        self.syncingEnabled = syncingEnabled
        changeObserver = NotificationCenter.default.publisher(for: .vaultPendingAccountsDidChange, object: storage)
            .sink { [weak self] notification in
                if let ids = notification.userInfo?[VaultStore.pendingIDsKey] as? [String] {
                    self?.updatePendingCount()
                    self?.engine?.schedule(ids)
                }
            }
        if syncingEnabled {
            accountObserver = NotificationCenter.default.publisher(for: .CKAccountChanged)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.accountDidChange() }
        }
    }

    func startIfEnabled() {
        guard syncingEnabled, storage.preferences.get(key: .cloudSync) else { return }
        Task { await startVerified(pull: true) }
    }

    /// The saved preference is insufficient to start CloudKit after an upgrade or account change.
    func startVerified(pull: Bool) async {
        guard storage.preferences.get(key: .cloudSync) else { stop(); return }
        let request = UUID()
        verification = request
        do {
            guard try storage.cloudReplacement() == nil else { stop(); return }
            let binding = try await connection.verifiedBinding()
            guard request == verification, storage.preferences.get(key: .cloudSync) else { return }
            guard let binding else {
                stop()
                noteSyncFailure(VaultUnlockError.headerConflict.userFacingMessage)
                return
            }
            if let engine, engine.binding != binding { stop(); verification = request }
            if let session = openSession() { try inbox.drain(scope: binding.stateIdentifier, session: session) }
            let pending = try storage.pendingAccounts().map(\.id)
            verified = binding
            pendingCount = pending.count
            storage.preferences.set(false, forKey: .cloudReconnect)
            lastError = nil
            guard syncingEnabled else { return }
            if engine == nil {
                let next = AccountSyncEngine(storage: storage, owner: self, binding: binding)
                engine = next
                next.start()
            }
            engine?.schedule(pending)
            if pull { engine?.pull() }
        } catch {
            if verification == request { connectionFailed(error) }
        }
    }

    private func updatePendingCount() {
        if let count = try? storage.pendingAccountCount() { pendingCount = count }
    }

    func stop() {
        verification = UUID()
        verified = nil
        if let old = engine {
            engine = nil
            let previous = cancellation
            let stopped = old.detach()
            cancellation = Task {
                await previous?.value
                await stopped?.cancelOperations()
            }
        }
    }

    func stopAndWait() async {
        stop()
        await cancellation?.value
    }

    func accountDidChange() {
        stop()
        connection.invalidate()
        if storage.preferences.get(key: .cloudSync) { storage.preferences.set(true, forKey: .cloudReconnect) }
        storage.preferences.set(false, forKey: .cloudSync)
        accountStatus = nil
        lastError = String(localized: "Reconnect iCloud")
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
            let ids = try storage.enqueueAll(clearSystemFields: false)
            engine?.schedule(ids)
        } catch {
            storeFailed()
        }
    }

    fileprivate func storeFailed() {
        stop()
        noteSyncFailure(VaultUnlockError.needsRecovery.userFacingMessage)
    }

    func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard let dict = userInfo as? [String: NSObject],
              let notification = CKNotification(fromRemoteNotificationDictionary: dict),
              notification.subscriptionID == nil || notification.subscriptionID == AccountSyncEngine.legacySubscriptionID,
              storage.preferences.get(key: .cloudSync) else { return .noData }
        if engine == nil { await startVerified(pull: false) }
        guard let engine else { return lastError == nil ? .noData : .failed }
        return await engine.fetch()
    }

    func refreshAccountStatus() async {
        accountStatus = try? await cloud.checkAccountStatus()
    }

    fileprivate func noteSyncSuccess() {
        updatePendingCount()
        lastSync = Date()
        lastError = nil
        storage.preferences.set(lastSync, for: .lastCloudSync)
    }

    func connectionFailed(_ error: Error) {
        stop()
        noteSyncFailure((error as? VaultUnlockError)?.userFacingMessage ?? error.localizedDescription)
    }

    fileprivate func noteSyncFailure(_ message: String) {
        lastError = message
    }
}

/// Retain the revision of the actual outgoing payload until CloudKit reports its result.
@MainActor
final class OutgoingAccountChanges {
    private let storage: VaultStore
    private var sent: [String: Int64] = [:]

    init(storage: VaultStore) { self.storage = storage }

    /// Remove deferred changes only from CKSyncEngine's transient queue. SwiftData retains
    /// the upload obligation and draining or resolving the packet schedules it again.
    func prepare(ids: [String], binding: CloudBinding) throws -> (records: [CKRecord], remove: [String]) {
        guard try storage.cloudBinding() == binding else { throw VaultUnlockError.headerConflict }
        let blocked = try CloudInbox(storage: storage).blockedIDs(scope: binding.stateIdentifier)
        var records: [CKRecord] = []
        var remove: [String] = []
        for id in ids {
            if blocked.contains(id) { remove.append(id); continue }
            if records.count == 199 { break }
            if let record = try record(for: id) { records.append(record) }
            else if try storage.account(id: id)?.needsSync != true { remove.append(id) }
        }
        return (records, remove)
    }

    private func record(for id: String) throws -> CKRecord? {
        guard sent[id] == nil, let row = try storage.account(id: id), row.needsSync else { return nil }
        sent[id] = row.localRevision
        return AccountCloudRecord.makeRecord(row)
    }

    func saved(_ record: CKRecord) throws -> Bool {
        let id = record.recordID.recordName
        guard let revision = sent.removeValue(forKey: id) else {
            return try storage.account(id: id)?.needsSync == true
        }
        return try storage.acknowledge(id: id, sentRevision: revision,
                                       systemFields: AccountCloudRecord.encodeSystemFields(record))
    }

    func failed(_ id: String) { sent.removeValue(forKey: id) }
    func finish() { sent.removeAll() }
}

@MainActor
private final class AccountSyncEngine: NSObject, CKSyncEngineDelegate {
    private let storage: VaultStore
    private let outgoing: OutgoingAccountChanges
    private weak var owner: SyncCoordinator?
    let binding: CloudBinding
    private var engine: CKSyncEngine?
    private let stateURL: URL
    private var fetching = false
    private var fetchFailed = false
    private var sendFailed = false
    private var receivedPackets = 0
    private var deferredState: CKSyncEngine.State.Serialization?

    static let legacySubscriptionID = "private_changes"

    init(storage: VaultStore, owner: SyncCoordinator, binding: CloudBinding) {
        self.binding = binding
        self.storage = storage
        self.outgoing = OutgoingAccountChanges(storage: storage)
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

    func detach() -> CKSyncEngine? {
        defer { engine = nil }
        return engine
    }

    func pull() {
        Task { _ = await fetch() }
    }

    func fetch() async -> UIBackgroundFetchResult {
        guard let running = engine else { return .noData }
        let previousCount = receivedPackets
        do {
            try await running.fetchChanges()
            guard running === engine, !fetchFailed else { return .failed }
            return receivedPackets == previousCount ? .noData : .newData
        } catch {
            if running === engine { owner?.noteSyncFailure(error.localizedDescription) }
            return .failed
        }
    }

    func schedule(_ ids: [String]) {
        guard let engine, !ids.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: ids.map { .saveRecord(AccountCloudRecord.recordID($0)) })
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard engine === syncEngine, let owner else { return }
        do {
            switch event {
            case .willFetchChanges:
                fetching = true
                fetchFailed = false
            case .willSendChanges:
                sendFailed = false
            case .stateUpdate(let update):
                if fetching { deferredState = update.stateSerialization }
                else if !fetchFailed { try saveState(update.stateSerialization) }
            case .fetchedRecordZoneChanges(let changes):
                guard await owner.allowsExchange(from: self) else { return }
                let modifications = changes.modifications.map(\.record).filter {
                    AccountCloudRecord.isAccount($0.recordID, type: $0.recordType)
                }
                let deletions = changes.deletions.filter { AccountCloudRecord.isAccount($0.recordID, type: $0.recordType) }
                    .map { (id: $0.recordID, type: $0.recordType) }
                guard !modifications.isEmpty || !deletions.isEmpty else { return }
                try owner.inbox.receive(modifications: modifications, deletions: deletions,
                                        scope: binding.stateIdentifier, session: owner.openSession())
                receivedPackets += modifications.count + deletions.count
            case .sentRecordZoneChanges(let sent):
                guard await owner.allowsExchange(from: self) else { return }
                try apply(sent, owner: owner)
            case .sentDatabaseChanges(let sent):
                if let failure = sent.failedZoneSaves.first?.error ?? sent.failedZoneDeletes.values.first {
                    sendFailed = true
                    owner.noteSyncFailure(failure.localizedDescription)
                }
            case .didFetchChanges:
                fetching = false
                if !fetchFailed {
                    if let deferredState { try saveState(deferredState) }
                    owner.noteSyncSuccess()
                }
                deferredState = nil
            case .didSendChanges:
                outgoing.finish()
                if !sendFailed { owner.noteSyncSuccess() }
            case .didFetchRecordZoneChanges(let fetched):
                if let error = fetched.error {
                    fetchFailed = true
                    owner.noteSyncFailure(error.localizedDescription)
                }
            case .accountChange(let change):
                if case .signIn(let user) = change.changeType, user.recordName == binding.accountID { break }
                owner.accountDidChange()
            default:
                break
            }
        } catch {
            fetchFailed = true
            owner.storeFailed()
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard engine === syncEngine, let owner, await owner.allowsExchange(from: self) else { return nil }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { change in
            guard case .saveRecord(let id) = change else { return false }
            return id.zoneID == AccountCloudRecord.zoneID && context.options.scope.contains(change)
        }
        guard !pending.isEmpty else { return nil }
        do {
            let fence = try await owner.cloud.syncFence(for: binding)
            guard engine === syncEngine else { return nil }
            let ids = pending.compactMap { change -> String? in
                guard case .saveRecord(let id) = change else { return nil }
                return id.recordName
            }
            let batch = try outgoing.prepare(ids: ids, binding: binding)
            syncEngine.state.remove(pendingRecordZoneChanges: batch.remove.map { .saveRecord(AccountCloudRecord.recordID($0)) })
            var records = batch.records
            guard !records.isEmpty else { return nil }
            records.append(fence)
            return CKSyncEngine.RecordZoneChangeBatch(recordsToSave: records, atomicByZone: true)
        } catch {
            if engine === syncEngine { owner.connectionFailed(error) }
            return nil
        }
    }

    private func apply(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, owner: SyncCoordinator) throws {
        for record in sent.savedRecords where record.recordID != CloudFenceState.recordID {
            if try outgoing.saved(record) { schedule([record.recordID.recordName]) }
        }
        for failure in sent.failedRecordSaves {
            sendFailed = true
            owner.noteSyncFailure(failure.error.localizedDescription)
            let id = failure.record.recordID
            guard id != CloudFenceState.recordID else { continue }
            outgoing.failed(id.recordName)
            if let remote = failure.error.serverRecord, remote.recordID == id {
                try owner.inbox.receive(modifications: [remote], deletions: [],
                                        scope: binding.stateIdentifier, session: owner.openSession())
            }
            if try storage.account(id: id.recordName)?.needsSync == true { schedule([id.recordName]) }
        }
    }

    private func loadState() -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization) throws {
        let data = try JSONEncoder().encode(state)
        try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
