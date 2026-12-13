import CloudKit
import Foundation
import SwiftData

struct CloudReplacement: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable { case reserve, clear, upload, publish }
    let id: UUID
    let preview: CloudVaultPreview
    let target: VaultHeader?
    let binding: CloudBinding?
    let manifest: [String: Int64]
    var phase: Phase = .reserve
}

@Model
final class StoredCloudReplacement {
    @Attribute(.unique) var id: String
    var data: Data
    init(_ job: CloudReplacement) throws {
        id = "replacement"
        data = try JSONEncoder().encode(job)
    }
}

extension VaultStore {
    func cloudReplacement() throws -> CloudReplacement? {
        try context().fetch(FetchDescriptor<StoredCloudReplacement>()).first.map {
            try JSONDecoder().decode(CloudReplacement.self, from: $0.data)
        }
    }

    func beginReplacement(_ job: CloudReplacement, verified: [AccountRecord]) throws {
        let context = try context()
        guard try cloudReplacement() == nil, try pendingPasswordChange() == nil else { throw VaultUnlockError.headerConflict }
        if job.target != nil {
            guard try accounts().sorted(by: { $0.id < $1.id }) == verified.sorted(by: { $0.id < $1.id }) else {
                throw VaultUnlockError.headerConflict
            }
        }
        context.insert(try StoredCloudReplacement(job))
        try context.save()
    }

    func advanceReplacement(_ job: CloudReplacement, to next: CloudReplacement.Phase) throws {
        let context = try context()
        guard let stored = try context.fetch(FetchDescriptor<StoredCloudReplacement>()).first,
              try JSONDecoder().decode(CloudReplacement.self, from: stored.data) == job else { throw VaultUnlockError.headerConflict }
        // Old reserve journals may already have enqueued rows. Keep them pending and
        // discard the previous generation's change tags only after both markers are ours.
        if job.phase == .reserve && next == .clear && job.target != nil {
            _ = try enqueueAll(in: context, clearSystemFields: true)
        }
        var updated = job
        updated.phase = next
        stored.data = try JSONEncoder().encode(updated)
        try context.save()
    }

    func abandonUnreserved(_ job: CloudReplacement) throws {
        let context = try context()
        guard job.phase == .reserve,
              let stored = try context.fetch(FetchDescriptor<StoredCloudReplacement>()).first,
              try JSONDecoder().decode(CloudReplacement.self, from: stored.data) == job else {
            throw VaultUnlockError.headerConflict
        }
        if let header = try context.fetch(FetchDescriptor<StoredVaultHeader>()).first {
            header.cloudBinding = nil
        }
        context.delete(stored)
        try context.save()
        if preferences.get(key: .cloudSync) { preferences.set(true, forKey: .cloudReconnect) }
        preferences.set(false, forKey: .cloudSync)
    }

    func finishReplacement(_ job: CloudReplacement) throws -> Bool {
        let context = try context()
        guard let stored = try context.fetch(FetchDescriptor<StoredCloudReplacement>()).first,
              try JSONDecoder().decode(CloudReplacement.self, from: stored.data) == job else { throw VaultUnlockError.headerConflict }
        if let target = job.target {
            guard try vaultHeader() == target else { throw VaultUnlockError.headerConflict }
            let rows = try accounts()
            guard rows.allSatisfy({ !$0.needsSync }) else { return false }
            guard Set(job.manifest.keys).isSubset(of: Set(rows.map(\.id))) else { throw VaultUnlockError.incompleteVault }
        }
        if let header = try context.fetch(FetchDescriptor<StoredVaultHeader>()).first {
            if let data = header.cloudBinding {
                let previous = try JSONDecoder().decode(CloudBinding.self, from: data)
                if previous.stateIdentifier != job.binding?.stateIdentifier {
                    try CloudInbox.discard(scope: previous.stateIdentifier, in: context)
                }
            }
            header.cloudBinding = try job.binding.map { try JSONEncoder().encode($0) }
        }
        context.delete(stored)
        try context.save()
        return true
    }
}

protocol ReplacementGateway: Sendable {
    func activeGeneration(account: String, vaultID: Data) async throws -> UUID?
    func syncFence(for binding: CloudBinding) async throws -> CKRecord
    func canAbandon(_ job: CloudReplacement) async throws -> Bool
    func reserve(_ job: CloudReplacement) async throws
    func clearRows(_ job: CloudReplacement) async throws
    func upload(_ rows: [AccountRecord], job: CloudReplacement) async throws -> [String: Data]
    func publish(_ job: CloudReplacement) async throws
}

/// Identical record type and fields to the vault header, in the account zone. A change to this
/// record rejects an in-flight batch carrying an older change tag, including all its account writes.
struct CloudFenceState: Codable, Equatable, Sendable {
    static let recordID = CKRecord.ID(recordName: "open2fa.sync-fence", zoneID: AccountCloudRecord.zoneID)
    var generation: UUID?
    var vaultID: Data?
    var owner: UUID?

    func allows(_ job: CloudReplacement) -> Bool {
        owner == job.id || (owner == nil && generation == job.id && vaultID == job.binding?.vaultID)
    }

    static func decode(_ record: CKRecord) throws -> Self {
        guard record.recordType == VaultHeader.recordType, record.recordID == recordID,
              let data = record["payload"] as? Data else { throw VaultUnlockError.headerConflict }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func fill(_ record: CKRecord) throws {
        record["payload"] = try JSONEncoder().encode(self)
        let revision = (record["revision"] as? NSNumber)?.int64Value ?? 0
        record["revision"] = NSNumber(value: revision == Int64.max ? 1 : revision + 1)
    }
}

/// While reserved, the existing default-zone header cannot be mistaken for an empty cloud.
/// A completed deletion leaves a CAS-able empty head, allowing a later create to claim it safely.
struct CloudHeadMarker: Codable, Equatable, Sendable {
    let replacement: UUID
    var finished: Bool
    static func decode(_ record: CKRecord) -> Self? {
        (record["payload"] as? Data).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
}

@MainActor
final class CloudReplacementService {
    private let storage: VaultStore
    private let cloud: any CloudGateway
    private weak var sync: SyncCoordinator?
    private var operation: Task<Void, Error>?

    init(storage: VaultStore, cloud: any CloudGateway, sync: SyncCoordinator) {
        self.storage = storage
        self.cloud = cloud
        self.sync = sync
    }

    func begin(preview: CloudVaultPreview, session currentSession: @autoclosure @escaping @MainActor () throws -> VaultSession?) async throws {
        guard operation == nil else { throw VaultUnlockError.headerConflict }
        if let pending = try storage.cloudReplacement() {
            guard pending.target == (try currentSession())?.header, preview.account == pending.preview.account else { throw VaultUnlockError.headerConflict }
            try await resume(session: try currentSession())
            return
        }
        try await preview.checkCurrent(in: cloud)
        let rows = try storage.accounts()
        let id = UUID()
        let session = try currentSession()
        let binding = try session.map { try CloudBinding(accountID: preview.account, dek: $0.dek, header: $0.header, generation: id) }
        if let session {
            guard try storage.vaultHeader() == session.header else { throw VaultUnlockError.headerConflict }
            try validate(rows, using: session)
        }
        let manifest = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.localRevision) })
        let job = CloudReplacement(id: id, preview: preview, target: session?.header, binding: binding, manifest: manifest)
        try storage.beginReplacement(job, verified: rows)
        try await resume(session: try currentSession())
    }

    func resume(session currentSession: @autoclosure @escaping @MainActor () throws -> VaultSession?) async throws {
        if let operation { try await operation.value; return }
        guard let initial = try storage.cloudReplacement() else { return }
        if let target = initial.target {
            guard let session = try currentSession() else { return }
            guard try storage.vaultHeader() == target, target.isAuthentic(dek: session.dek) else { throw VaultUnlockError.headerConflict }
        }
        let task = Task { try await self.run(initial, currentSession: currentSession) }
        operation = task
        defer { operation = nil }
        try await task.value
    }

    private func run(_ initial: CloudReplacement, currentSession: @MainActor () throws -> VaultSession?) async throws {
        await sync?.stopAndWait()
        while let job = try storage.cloudReplacement() {
            guard job.id == initial.id, try await cloud.accountIdentifier() == job.preview.account else {
                throw VaultUnlockError.headerConflict
            }
            switch job.phase {
            case .reserve:
                do {
                    try await cloud.reserve(job)
                } catch VaultUnlockError.headerConflict {
                    // A transport failure is never proof of a rejected reservation.
                    if try await cloud.canAbandon(job), try await cloud.accountIdentifier() == job.preview.account {
                        try storage.abandonUnreserved(job)
                    }
                    throw VaultUnlockError.headerConflict
                }
                try storage.advanceReplacement(job, to: .clear)
            case .clear:
                if job.target != nil {
                    guard let session = try currentSession() else { throw AccountEditorError.locked }
                    let rows = try storage.accounts()
                    guard Set(job.manifest.keys).isSubset(of: Set(rows.map(\.id))) else { throw VaultUnlockError.incompleteVault }
                    try validate(rows, using: session)
                }
                try await cloud.clearRows(job)
                try storage.advanceReplacement(job, to: .upload)
            case .upload, .publish:
                if job.target != nil {
                    guard let session = try currentSession() else { throw AccountEditorError.locked }
                    let pending = try storage.accounts().filter(\.needsSync)
                    if !pending.isEmpty {
                        let batch = Array(pending.prefix(100))
                        try validate(batch, using: session)
                        let saved = try await cloud.upload(batch, job: job)
                        guard saved.count == batch.count else { throw VaultUnlockError.cloudUnavailable }
                        for row in batch {
                            guard let fields = saved[row.id] else { throw VaultUnlockError.cloudUnavailable }
                            _ = try storage.acknowledge(id: row.id, sentRevision: row.localRevision, systemFields: fields)
                        }
                        continue
                    }
                }
                if job.phase == .upload {
                    try storage.advanceReplacement(job, to: .publish)
                    continue
                }
                try await cloud.publish(job)
                guard try await cloud.accountIdentifier() == job.preview.account else { throw VaultUnlockError.headerConflict }
                if try storage.finishReplacement(job) {
                    storage.preferences.set(job.target != nil, forKey: .cloudSync)
                    sync?.connection.didCompleteReplacement()
                    if job.target != nil { await sync?.startVerified(pull: true) }
                    return
                }
            }
        }
    }

    private func validate(_ rows: [AccountRecord], using session: VaultSession) throws {
        let crypto = CryptoService(key: session.dek, legacyKey: session.legacyKey)
        defer { crypto.wipe() }
        guard !rows.contains(where: { $0.id == CloudFenceState.recordID.recordName }) else { throw VaultUnlockError.headerConflict }
        for row in rows where !row.isDeleted {
            guard AccountData(record: row, cm: crypto)?.id == row.id else { throw VaultUnlockError.incompleteVault }
        }
    }
}

extension LiveCloudGateway {
    func activeGeneration(account: String, vaultID: Data) async throws -> UUID? {
        guard try await accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
        guard let record = try await optionalRecord(CloudFenceState.recordID) else { return nil }
        let state = try CloudFenceState.decode(record)
        guard state.owner == nil, state.vaultID == nil || state.vaultID == vaultID else { throw VaultUnlockError.headerConflict }
        return state.generation
    }

    func syncFence(for binding: CloudBinding) async throws -> CKRecord {
        guard try await accountIdentifier() == binding.accountID else { throw VaultUnlockError.headerConflict }
        let (record, state) = try await fence()
        guard state.owner == nil, state.generation == binding.generation,
              state.vaultID == nil || state.vaultID == binding.vaultID else { throw VaultUnlockError.headerConflict }
        var active = state
        active.vaultID = binding.vaultID
        try active.fill(record)
        return record
    }

    func canAbandon(_ job: CloudReplacement) async throws -> Bool {
        try await checkAccount(job)
        let head = try await optionalRecord(CloudKitService.headerID)
        guard head.flatMap(CloudHeadMarker.decode) == nil else { return false }
        let state = try await optionalRecord(CloudFenceState.recordID).map(CloudFenceState.decode)
        guard state?.owner == nil, state?.generation != job.id else { return false }
        let current = try head.map(CloudKitService.checkedHeader)
        if current != job.preview.header { return true }
        guard current == nil else { return false }
        return try await Set(fetchPublicEncryptData()) != Set(job.preview.legacy)
    }

    func reserve(_ job: CloudReplacement) async throws {
        try await checkAccount(job)
        let id = CloudKitService.headerID
        let head = try await optionalRecord(id) ?? CKRecord(recordType: VaultHeader.recordType, recordID: id)
        if CloudHeadMarker.decode(head)?.replacement != job.id {
            if let marker = CloudHeadMarker.decode(head) {
                guard marker.finished, job.preview.header == nil else { throw VaultUnlockError.headerConflict }
            } else if head.recordChangeTag != nil {
                guard try CloudKitService.checkedHeader(head) == job.preview.header else { throw VaultUnlockError.headerConflict }
            } else {
                guard job.preview.header == nil else { throw VaultUnlockError.headerConflict }
            }
            if job.preview.header == nil {
                guard Set(try await fetchPublicEncryptData()) == Set(job.preview.legacy) else { throw VaultUnlockError.headerConflict }
            }
            head["payload"] = try JSONEncoder().encode(CloudHeadMarker(replacement: job.id, finished: false))
            try await checkAccount(job)
            _ = try await saveCAS(head)
        }
        let (record, state) = try await fence()
        if state.owner == job.id { return }
        guard state.owner == nil else { throw VaultUnlockError.headerConflict }
        var reserved = state
        reserved.owner = job.id
        try reserved.fill(record)
        try await checkAccount(job)
        _ = try await saveCAS(record)
    }

    func clearRows(_ job: CloudReplacement) async throws {
        try await checkAccount(job)
        var token: CKServerChangeToken?
        var ids = Set<CKRecord.ID>()
        while true {
            let page = try await CloudKitService.database.recordZoneChanges(inZoneWith: AccountCloudRecord.zoneID, since: token, desiredKeys: [])
            for (id, result) in page.modificationResultsByID {
                if try result.get().record.recordType == AccountCloudRecord.recordType { ids.insert(id) }
            }
            for deletion in page.deletions { ids.remove(deletion.recordID) }
            token = page.changeToken
            if !page.moreComing { break }
        }
        while !ids.isEmpty {
            let batch = Array(ids.prefix(100))
            let record = try await ownedFence(job, publishedAllowed: false)
            let result = try await CloudKitService.database.modifyRecords(saving: [record], deleting: batch,
                                                                          savePolicy: .ifServerRecordUnchanged, atomically: true)
            guard result.saveResults.count == 1, result.deleteResults.count == batch.count else { throw VaultUnlockError.cloudUnavailable }
            for outcome in result.saveResults.values { _ = try outcome.get() }
            for outcome in result.deleteResults.values { try outcome.get() }
            ids.subtract(batch)
        }
        _ = try await ownedFence(job, publishedAllowed: false)
        try await CloudKitService.deleteAllPublicEncryptData()
    }

    func upload(_ rows: [AccountRecord], job: CloudReplacement) async throws -> [String: Data] {
        let ids = rows.map { AccountCloudRecord.recordID($0.id) }
        guard !ids.contains(CloudFenceState.recordID) else { throw VaultUnlockError.headerConflict }
        let fetched = try await CloudKitService.database.records(for: ids)
        let records = try rows.map { row in
            var proposed = row
            guard let result = fetched[AccountCloudRecord.recordID(row.id)] else { throw VaultUnlockError.cloudUnavailable }
            do {
                let current = try result.get()
                guard current.recordType == AccountCloudRecord.recordType else { throw VaultUnlockError.headerConflict }
                proposed.systemFields = AccountCloudRecord.encodeSystemFields(current)
            } catch let error as CKError where error.code == .unknownItem {
                proposed.systemFields = nil
            }
            return AccountCloudRecord.makeRecord(proposed)
        }
        let record = try await ownedFence(job, publishedAllowed: true)
        let result = try await CloudKitService.database.modifyRecords(saving: records + [record], deleting: [],
                                                                       savePolicy: .ifServerRecordUnchanged, atomically: true)
        guard result.saveResults.count == records.count + 1 else { throw VaultUnlockError.cloudUnavailable }
        var acknowledged: [String: Data] = [:]
        for (id, outcome) in result.saveResults {
            let saved = try outcome.get()
            if id != CloudFenceState.recordID { acknowledged[id.recordName] = AccountCloudRecord.encodeSystemFields(saved) }
        }
        return acknowledged
    }

    func publish(_ job: CloudReplacement) async throws {
        try await checkAccount(job)
        let (fenceRecord, state) = try await fence()
        guard state.allows(job) else { throw VaultUnlockError.headerConflict }
        if state.owner == nil { return } // The final confirmation may have been lost.
        guard let head = try await optionalRecord(CloudKitService.headerID) else { throw VaultUnlockError.headerConflict }
        if let marker = CloudHeadMarker.decode(head), marker.replacement == job.id {
            if let target = job.target { try target.fill(head) }
            else { head["payload"] = try JSONEncoder().encode(CloudHeadMarker(replacement: job.id, finished: true)) }
            try await checkAccount(job)
            _ = try await saveCAS(head)
        } else {
            guard let target = job.target, try CloudKitService.checkedHeader(head) == target else { throw VaultUnlockError.headerConflict }
        }
        let active = CloudFenceState(generation: job.id, vaultID: job.binding?.vaultID, owner: nil)
        try active.fill(fenceRecord)
        try await checkAccount(job)
        _ = try await saveCAS(fenceRecord)
    }

    private func checkAccount(_ job: CloudReplacement) async throws {
        guard try await accountIdentifier() == job.preview.account else { throw VaultUnlockError.headerConflict }
    }

    private func ownedFence(_ job: CloudReplacement, publishedAllowed: Bool) async throws -> CKRecord {
        let (record, state) = try await fence()
        guard state.owner == job.id || (publishedAllowed && state.allows(job)) else { throw VaultUnlockError.headerConflict }
        try state.fill(record)
        try await checkAccount(job)
        return record
    }

    private func fence() async throws -> (CKRecord, CloudFenceState) {
        if let current = try await optionalRecord(CloudFenceState.recordID) {
            return (current, try CloudFenceState.decode(current))
        }
        _ = try await CloudKitService.database.save(CKRecordZone(zoneID: AccountCloudRecord.zoneID))
        let record = CKRecord(recordType: VaultHeader.recordType, recordID: CloudFenceState.recordID)
        return (record, CloudFenceState())
    }

    private func optionalRecord(_ id: CKRecord.ID) async throws -> CKRecord? {
        do { return try await CloudKitService.database.record(for: id) }
        catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound { return nil }
    }

    private func saveCAS(_ record: CKRecord) async throws -> CKRecord {
        let result = try await CloudKitService.database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
        guard let outcome = result.saveResults[record.recordID] else { throw VaultUnlockError.cloudUnavailable }
        return try outcome.get()
    }
}

#if DEBUG
extension InMemoryCloudGateway {
    func activeGeneration(account: String, vaultID: Data) async throws -> UUID? {
        try await checkAvailability(account)
        return try lock.withLock {
            guard fence.owner == nil, fence.vaultID == nil || fence.vaultID == vaultID else { throw VaultUnlockError.headerConflict }
            return fence.generation
        }
    }

    func syncFence(for binding: CloudBinding) async throws -> CKRecord {
        guard try await activeGeneration(account: binding.accountID, vaultID: binding.vaultID) == binding.generation else {
            throw VaultUnlockError.headerConflict
        }
        let record = CKRecord(recordType: VaultHeader.recordType, recordID: CloudFenceState.recordID)
        try lock.withLock { try fence.fill(record) }
        return record
    }

    func canAbandon(_ job: CloudReplacement) async throws -> Bool {
        try await checkAvailability(job.preview.account)
        return lock.withLock {
            headMarker == nil && fence.owner == nil && fence.generation != job.id &&
                (header != job.preview.header || (header == nil && Set(publicData) != Set(job.preview.legacy)))
        }
    }

    func reserve(_ job: CloudReplacement) async throws {
        await beforeReserve?()
        try await checkAvailability(job.preview.account)
        try lock.withLock {
            if fence.owner == job.id { return }
            guard fence.owner == nil, headMarker == nil || headMarker?.finished == true || headMarker?.replacement == job.id,
                  header == job.preview.header, header != nil || Set(publicData) == Set(job.preview.legacy)
            else { throw VaultUnlockError.headerConflict }
            headMarker = CloudHeadMarker(replacement: job.id, finished: false)
        }
        try await afterHeadReservation?()
        try await checkAvailability(job.preview.account)
        try lock.withLock {
            guard headMarker?.replacement == job.id, fence.owner == nil || fence.owner == job.id else {
                throw VaultUnlockError.headerConflict
            }
            fence.owner = job.id
        }
        try await replacementHook?(.reserve)
    }

    func clearRows(_ job: CloudReplacement) async throws {
        try await checkAvailability(job.preview.account)
        try lock.withLock {
            guard fence.owner == job.id else { throw VaultUnlockError.headerConflict }
            replacementRows.removeAll()
            hasAccounts = false
            publicData.removeAll()
            deleteAccountsCount += 1
            deleteMetadataCount += 1
        }
        try await replacementHook?(.clear)
    }

    func upload(_ rows: [AccountRecord], job: CloudReplacement) async throws -> [String: Data] {
        try await checkAvailability(job.preview.account)
        let result = try lock.withLock {
            guard fence.allows(job) else { throw VaultUnlockError.headerConflict }
            var saved: [String: Data] = [:]
            for row in rows {
                replacementRows[row.id] = row
                saved[row.id] = Data(UUID().uuidString.utf8)
            }
            hasAccounts = !replacementRows.isEmpty
            return saved
        }
        try await replacementHook?(.upload)
        return result
    }

    func publish(_ job: CloudReplacement) async throws {
        try await checkAvailability(job.preview.account)
        try lock.withLock {
            guard fence.allows(job) else { throw VaultUnlockError.headerConflict }
            if fence.owner != nil {
                header = job.target
                headMarker = job.target == nil ? CloudHeadMarker(replacement: job.id, finished: true) : nil
                fence = CloudFenceState(generation: job.id, vaultID: job.binding?.vaultID, owner: nil)
            }
        }
        try await replacementHook?(.publish)
    }

    private func checkAvailability(_ account: String) async throws {
        guard try await accountIdentifier() == account else { throw VaultUnlockError.headerConflict }
    }
}
#endif
