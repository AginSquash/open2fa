import Foundation
import CloudKit
import CoreData
import SQLite3
import SwiftData

extension Notification.Name {
    static let vaultPendingAccountsDidChange = Notification.Name("open2fa.vaultPendingAccountsDidChange")
    static let vaultStoreDidChange = Notification.Name("open2fa.vaultStoreDidChange")
}

@Model
final class StoredAccount {
    @Attribute(.unique) var id: String
    var iv: Data
    var accountData: Data
    var cipherVersion: Int
    var tombstone: Bool
    var modifiedAt: Date
    var systemFields: Data?
    var needsSync: Bool
    var localRevision: Int64 = 0
    var lastAcknowledgedRevision: Int64 = -1

    init(_ record: AccountRecord) {
        id = record.id
        iv = record.iv
        accountData = record.accountData
        cipherVersion = record.cipherVersion
        tombstone = record.isDeleted
        modifiedAt = record.modifiedAt
        systemFields = record.systemFields
        needsSync = record.needsSync
        localRevision = record.localRevision
    }

    func fill(_ record: AccountRecord) {
        iv = record.iv
        accountData = record.accountData
        cipherVersion = record.cipherVersion
        tombstone = record.isDeleted
        modifiedAt = record.modifiedAt
        systemFields = record.systemFields
        needsSync = record.needsSync
    }

    func markForUpload() throws {
        guard localRevision < Int64.max else { throw VaultStoreError.revisionExhausted }
        localRevision += 1
        needsSync = true
    }

    var record: AccountRecord {
        AccountRecord(id: id, iv: iv, accountData: accountData, cipherVersion: cipherVersion,
                      isDeleted: tombstone, modifiedAt: modifiedAt, systemFields: systemFields, needsSync: needsSync, localRevision: localRevision)
    }
}

@Model
final class StoredVaultHeader {
    @Attribute(.unique) var id: String
    var payload: Data
    var cloudBinding: Data?
    var pendingPasswordChange: Data?

    init(id: String = StoredVaultHeader.singletonID, payload: Data) {
        self.id = id
        self.payload = payload
    }

    static let singletonID = "header"
}

/// Kept in the same store as the migrated rows. Old UserDefaults flags cannot attest to a copy.
@Model
final class StoredRealmMigration {
    @Attribute(.unique) var id: String
    var sourceDigest: Data

    init(sourceDigest: Data) {
        self.id = "realm"
        self.sourceDigest = sourceDigest
    }
}

/// Only encrypted envelopes and the verified cloud identity are written to the journal.
struct PendingPasswordChange: Codable, Equatable {
    let previous: VaultHeader
    let proposed: VaultHeader
    let binding: CloudBinding
    let updatedBinding: CloudBinding
}

enum VaultStoreError: Error {
    case unavailable
    case revisionExhausted
    case unsupportedHeader
    case unsupportedCipherVersion(Int)
    case emptyCiphertext
}

@MainActor
final class VaultStore {
    nonisolated static let changedIDsKey = "changedAccountIDs"
    nonisolated static let originKey = "accountChangeOrigin"
    nonisolated static let pendingIDsKey = "pendingAccountIDs"

    enum Checkpoint: Equatable {
        case receiveCloudBatch, commitImport, commitEdit
        case readAccounts, readAccount, readHeader
        case copyRows, copyHeader, verifyCopy, deleteSource, commitCipherMigration, finishPasswordChange
    }

    static var schema: Schema { Schema([StoredCloudReplacement.self, StoredAccount.self, StoredVaultHeader.self, StoredRealmMigration.self, StoredCloudPacket.self]) }

    private(set) var accountGeneration: UInt64 = 0
    private var container: ModelContainer?
    private var startupError: Error?
    var migrationFailed: Bool { startupError != nil }
    private let diskURL: URL?
    private let legacyURL: URL
    let preferences: UserDefaultsService
    private var defaults: UserDefaults { preferences.defaults }
    private let checkpoint: (Checkpoint) throws -> Void

    init(inMemory: Bool, url: URL? = nil, legacyRealmURL: URL? = nil,
         defaults: UserDefaults? = nil, checkpoint: @escaping (Checkpoint) throws -> Void = { _ in }) {
        diskURL = inMemory ? nil : (url ?? Self.storeURL())
        legacyURL = legacyRealmURL ?? RealmMigrator.legacyFileURL
        self.preferences = UserDefaultsService(defaults ?? (inMemory ? UserDefaultsService.isolatedSuite() : .standard))
        self.checkpoint = checkpoint
        if inMemory { start() }
    }

    /// Opening a disk database and copying Realm are explicit startup operations. A transient
    /// failure leaves reads closed and can be retried on this same store.
    @discardableResult
    func start() -> Self {
        guard container == nil else { return self }
        startupError = nil
        do {
            if let diskURL {
                try FileManager.default.createDirectory(at: diskURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            container = try Self.open(at: diskURL)
            if let diskURL {
                Self.protect(diskURL)
                try RealmMigrator.migrateIfNeeded(into: self, fileURL: legacyURL, defaults: defaults)
            }
        } catch {
            container = nil
            startupError = error
        }
        return self
    }

    private static func open(at url: URL?) throws -> ModelContainer {
        let schema = Self.schema
        let config: ModelConfiguration
        if let url {
            config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [config])
    }

    func checkCloudBatchWrite() throws { try checkpoint(.receiveCloudBatch) }

    /// Use a fresh context for each operation. Throwing before save discards the entire operation.
    func context() throws -> ModelContext {
        if let startupError { throw startupError }
        guard let container else { throw VaultStoreError.unavailable }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    nonisolated static func storeURL() -> URL {
        let folder: URL
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id) {
            folder = group
        } else {
            folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("open2fa", isDirectory: true)
        }
        return folder.appendingPathComponent("vault.store")
    }

    private static func protect(_ url: URL) {
        let names = [url.lastPathComponent, url.lastPathComponent + "-wal", url.lastPathComponent + "-shm"]
        for name in names {
            let file = url.deletingLastPathComponent().appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: file.path
            )
        }
    }

    // MARK: Accounts

    private func records(in context: ModelContext) throws -> [AccountRecord] {
        try checkpoint(.readAccounts)
        return try context.fetch(FetchDescriptor<StoredAccount>()).map { try Self.checkedRecord($0.record) }
    }

    static func checkedRecord(_ record: AccountRecord) throws -> AccountRecord {
        guard record.cipherVersion == 1 || record.cipherVersion == KDFParams.current.cipherVersion else {
            throw VaultStoreError.unsupportedCipherVersion(record.cipherVersion)
        }
        guard record.isDeleted || !record.accountData.isEmpty else { throw VaultStoreError.emptyCiphertext }
        return record
    }

    func liveAccountIDs() throws -> [String] {
        var query = FetchDescriptor<StoredAccount>(predicate: #Predicate { !$0.tombstone })
        query.propertiesToFetch = [\.id]
        return try context().fetch(query).map(\.id)
    }

    func liveAccountCount() throws -> Int {
        let query = FetchDescriptor<StoredAccount>(predicate: #Predicate { !$0.tombstone })
        return try context().fetchCount(query)
    }

    func accounts() throws -> [AccountRecord] {
        try records(in: context())
    }

    func account(id: String) throws -> AccountRecord? {
        try checkpoint(.readAccount)
        return try fetchAccount(id, in: context()).map { try Self.checkedRecord($0.record) }
    }

    /// Check integrity and presence without materializing the ciphertext of every account.
    func containsAccounts(liveOnly: Bool = false) throws -> Bool {
        let context = try context()
        try checkpoint(.readAccounts)
        let current = KDFParams.current.cipherVersion
        let empty = Data()
        var invalid = FetchDescriptor<StoredAccount>(predicate: #Predicate {
            ($0.cipherVersion != 1 && $0.cipherVersion != current) || (!$0.tombstone && $0.accountData == empty)
        })
        invalid.fetchLimit = 1
        if let row = try context.fetch(invalid).first { _ = try Self.checkedRecord(row.record) }

        var rows = FetchDescriptor<StoredAccount>()
        if liveOnly { rows.predicate = #Predicate { !$0.tombstone } }
        rows.fetchLimit = 1
        return try !context.fetchIdentifiers(rows).isEmpty
    }

    func hasLiveCiphertext() throws -> Bool { try containsAccounts(liveOnly: true) }

    private func storedAccounts(_ ids: Set<String>, in context: ModelContext) throws -> [String: StoredAccount] {
        let keys = Array(ids)
        var rows: [String: StoredAccount] = [:]
        for offset in stride(from: 0, to: keys.count, by: 500) {
            let group = Array(keys[offset..<min(offset + 500, keys.count)])
            let query = FetchDescriptor<StoredAccount>(predicate: #Predicate { group.contains($0.id) })
            for row in try context.fetch(query) { rows[row.id] = row }
        }
        return rows
    }

    func accounts(ids: Set<String>) throws -> [AccountRecord] {
        try checkpoint(.readAccounts)
        return try storedAccounts(ids, in: context()).values.map { try Self.checkedRecord($0.record) }
    }

    func upsert(_ records: [AccountRecord]) throws {
        let context = try context()
        guard !records.isEmpty else { return }
        let ids = Set(records.map(\.id))
        var rows = try storedAccounts(ids, in: context)
        for record in records {
            if let existing = rows[record.id] {
                existing.fill(record)
            } else {
                let row = StoredAccount(record)
                rows[row.id] = row
                context.insert(row)
            }
        }
        try saveChanges(in: context, changedIDs: Array(ids))
    }

    func pendingAccountCount() throws -> Int {
        try context().fetchCount(FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.needsSync }))
    }

    func pendingAccounts() throws -> [AccountRecord] {
        let context = try context()
        let rows = try context.fetch(FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.needsSync }))
        return try rows.map { try Self.checkedRecord($0.record) }
    }

    /// The ciphertext, tombstone and durable send obligation change in a single save.
    func saveLocalChanges(_ changes: [AccountRecord], expectedImportRows: [AccountRecord]? = nil,
                          checking originals: [String: AccountRecord]? = nil,
                          creating header: VaultHeader? = nil, origin: UUID? = nil) throws {
        let context = try context()
        if let expectedImportRows {
            let actual = try records(in: context).sorted { $0.id < $1.id }
            let expected = expectedImportRows.sorted { $0.id < $1.id }
            guard actual.elementsEqual(expected, by: LegacyVaultSnapshot.matches) else { throw TransferError.importChanged }
        }
        if let header {
            guard try fetchHeader(in: context) == nil, try context.fetchCount(FetchDescriptor<StoredAccount>()) == 0 else {
                throw TransferError.importChanged
            }
            try writeHeader(header, in: context)
        }
        guard !changes.isEmpty || header != nil else { return }
        let ids = Array(Set(changes.map(\.id)))
        var rows = try storedAccounts(Set(ids), in: context)
        if let originals {
            for id in ids {
                if let before = originals[id] {
                    guard let current = rows[id]?.record, current.isLive else { throw AccountEditorError.notFound }
                    guard LegacyVaultSnapshot.matches(before, current) else { throw AccountEditorError.changed }
                } else if rows[id] != nil {
                    throw AccountEditorError.changed
                }
            }
        }
        for change in changes {
            var record = try Self.checkedRecord(change)
            let stored: StoredAccount
            if let existing = rows[record.id] {
                record.systemFields = existing.systemFields
                existing.fill(record)
                stored = existing
            } else {
                record.systemFields = nil
                record.localRevision = 0
                stored = StoredAccount(record)
                context.insert(stored)
                rows[stored.id] = stored
            }
            try stored.markForUpload()
        }
        do {
            if expectedImportRows != nil { try checkpoint(.commitImport) }
            if originals != nil { try checkpoint(.commitEdit) }
            try saveChanges(in: context, pendingIDs: ids, changedIDs: ids, origin: origin)
        } catch where Self.isOutOfSpace(error) {
            throw AccountEditorError.notEnoughSpace
        }
    }

    /// SwiftData can wrap a failed disk write in a Core Data save error.
    private static func isOutOfSpace(_ error: Error) -> Bool {
        var cause: NSError? = error as NSError
        var visited = Set<ObjectIdentifier>()
        while let current = cause, visited.insert(ObjectIdentifier(current)).inserted {
            switch (current.domain, current.code) {
            case (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue),
                 (NSPOSIXErrorDomain, Int(ENOSPC)),
                 (NSSQLiteErrorDomain, Int(SQLITE_FULL)):
                return true
            default:
                cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return false
    }

    func enqueueAll(clearSystemFields: Bool) throws -> [String] {
        let context = try context()
        let ids = try enqueueAll(in: context, clearSystemFields: clearSystemFields)
        try context.save()
        notifyPending(ids)
        return ids
    }

    func enqueueAll(in context: ModelContext, clearSystemFields: Bool) throws -> [String] {
        let rows = try context.fetch(FetchDescriptor<StoredAccount>())
        for row in rows {
            if clearSystemFields {
                row.systemFields = nil
                row.lastAcknowledgedRevision = -1
            }
            try row.markForUpload()
        }
        return rows.map(\.id)
    }

    /// Returns true while a newer local edit still requires delivery.
    func acknowledge(id: String, sentRevision: Int64, systemFields: Data) throws -> Bool {
        let context = try context()
        let pending = try acknowledge(id: id, sentRevision: sentRevision, systemFields: systemFields, in: context)
        try context.save()
        return pending
    }

    func acknowledge(id: String, sentRevision: Int64, systemFields: Data, in context: ModelContext) throws -> Bool {
        guard let row = try fetchAccount(id, in: context), row.needsSync else { return false }
        guard sentRevision >= 0, sentRevision <= row.localRevision, sentRevision > row.lastAcknowledgedRevision else {
            return true
        }
        row.systemFields = systemFields
        row.lastAcknowledgedRevision = sentRevision
        row.needsSync = sentRevision != row.localRevision
        return row.needsSync
    }

    // MARK: Header

    static func decodeHeader(_ payload: Data) throws -> VaultHeader {
        let header = try JSONDecoder().decode(VaultHeader.self, from: payload)
        guard header.isSupported, header.formatVersion == VaultHeader.currentFormat, header.minReaderVersion > 0 else {
            throw VaultStoreError.unsupportedHeader
        }
        return header
    }

    private func header(in context: ModelContext, checkingJournals: Bool = false) throws -> VaultHeader? {
        try checkpoint(.readHeader)
        guard let stored = try fetchHeader(in: context) else { return nil }
        if checkingJournals {
            let decoder = JSONDecoder()
            if let bytes = stored.cloudBinding { _ = try decoder.decode(CloudBinding.self, from: bytes) }
            if let bytes = stored.pendingPasswordChange { _ = try decoder.decode(PendingPasswordChange.self, from: bytes) }
        }
        return try Self.decodeHeader(stored.payload)
    }

    func startupHeader() throws -> VaultHeader? {
        try header(in: context(), checkingJournals: true)
    }

    func vaultHeader() throws -> VaultHeader? {
        try header(in: context())
    }

    func saveVaultHeader(_ header: VaultHeader) throws {
        let context = try context()
        try writeHeader(header, in: context)
        try context.save()
    }

    func saveVaultHeader(_ header: VaultHeader, replacing expected: VaultHeader) throws {
        let context = try context()
        guard let stored = try fetchHeader(in: context), try Self.decodeHeader(stored.payload) == expected,
              stored.pendingPasswordChange == nil else { throw VaultUnlockError.headerConflict }
        stored.payload = try JSONEncoder().encode(header)
        try context.save()
    }

    func cloudBinding() throws -> CloudBinding? {
        try fetchHeader(in: context())?.cloudBinding.map { try JSONDecoder().decode(CloudBinding.self, from: $0) }
    }

    func clearCloudBinding() throws {
        let context = try context()
        guard let stored = try fetchHeader(in: context) else { return }
        // The server may already have accepted the password change. Keep its account-scoped
        // journal across sign-out; resolving it never re-enables a revoked binding.
        stored.cloudBinding = nil
        try context.save()
    }

    func persistCloudBinding(_ binding: CloudBinding?, replacing expectedLocal: VaultHeader?, with newHeader: VaultHeader? = nil,
                             snapshot: [CKRecord]? = nil) throws {
        let context = try context()
        let existing = try fetchHeader(in: context)
        guard try existing.map({ try Self.decodeHeader($0.payload) }) == expectedLocal else { throw VaultUnlockError.headerConflict }

        let stored: StoredVaultHeader
        if let existing {
            guard existing.pendingPasswordChange == nil else { throw VaultUnlockError.passwordChangePending }
            stored = existing
        } else {
            guard let newHeader, try context.fetchCount(FetchDescriptor<StoredAccount>()) == 0 else {
                throw VaultUnlockError.headerConflict
            }
            stored = StoredVaultHeader(payload: try JSONEncoder().encode(newHeader))
            context.insert(stored)
        }
        let prior = try stored.cloudBinding.map { try JSONDecoder().decode(CloudBinding.self, from: $0) }
        var pendingIDs = [String]()
        if let snapshot, let binding, binding.stateIdentifier != prior?.stateIdentifier {
            let present = Set(snapshot.map { $0.recordID.recordName })
            var missing: [(id: CKRecord.ID, type: String)] = []
            for row in try context.fetch(FetchDescriptor<StoredAccount>()) where !present.contains(row.id) {
                if row.systemFields != nil && !row.tombstone {
                    // This account had a server version. Absence could be a physical deletion.
                    missing.append((AccountCloudRecord.recordID(row.id), AccountCloudRecord.recordType))
                } else {
                    row.systemFields = nil
                    if !row.needsSync { try row.markForUpload() }
                    pendingIDs.append(row.id)
                }
            }
            try CloudInbox.stage(modifications: snapshot, deletions: missing, scope: binding.stateIdentifier, in: context)
            try checkCloudBatchWrite()
        }
        if let newHeader { stored.payload = try JSONEncoder().encode(newHeader) }
        stored.cloudBinding = try binding.map { try JSONEncoder().encode($0) }
        try context.save()
        notifyPending(pendingIDs)
    }

    func pendingPasswordChange() throws -> PendingPasswordChange? {
        try fetchHeader(in: context())?.pendingPasswordChange.map { try JSONDecoder().decode(PendingPasswordChange.self, from: $0) }
    }

    func beginPasswordChange(_ change: PendingPasswordChange) throws {
        let context = try context()
        guard let stored = try fetchHeader(in: context),
              try Self.decodeHeader(stored.payload) == change.previous,
              let bytes = stored.cloudBinding, try JSONDecoder().decode(CloudBinding.self, from: bytes) == change.binding
        else { throw VaultUnlockError.headerConflict }
        guard stored.pendingPasswordChange == nil else { throw VaultUnlockError.passwordChangePending }
        stored.pendingPasswordChange = try JSONEncoder().encode(change)
        try context.save()
    }

    func resolvePasswordChange(_ change: PendingPasswordChange, committed: Bool) throws {
        let context = try context()
        guard let stored = try fetchHeader(in: context) else { throw VaultUnlockError.headerConflict }
        let current = try Self.decodeHeader(stored.payload)
        if committed, current == change.proposed, stored.pendingPasswordChange == nil { return }
        guard let journal = stored.pendingPasswordChange,
              try JSONDecoder().decode(PendingPasswordChange.self, from: journal) == change,
              current == change.previous else { throw VaultUnlockError.headerConflict }
        let active = try stored.cloudBinding.map { try JSONDecoder().decode(CloudBinding.self, from: $0) }
        guard active == nil || active == change.binding else { throw VaultUnlockError.headerConflict }
        if committed {
            stored.payload = try JSONEncoder().encode(change.proposed)
            if active != nil { stored.cloudBinding = try JSONEncoder().encode(change.updatedBinding) }
            try checkpoint(.finishPasswordChange)
        }
        stored.pendingPasswordChange = nil
        try context.save()
    }

    private func writeHeader(_ header: VaultHeader, in context: ModelContext) throws {
        let payload = try JSONEncoder().encode(header)
        if let stored = try fetchHeader(in: context) {
            stored.payload = payload
        } else {
            context.insert(StoredVaultHeader(payload: payload))
        }
    }

    func deleteVaultHeader() throws {
        let context = try context()
        guard let existing = try fetchHeader(in: context) else { return }
        context.delete(existing)
        try context.save()
    }

    /// Records and header in one save, so a crash cannot leave them out of step.
    func commitMigration(updates: [AccountBlobUpdate], header: VaultHeader) throws {
        let context = try context()
        var ids = try updateBlobs(updates, in: context)
        let tombstones = try context.fetch(FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.tombstone }))
        for object in tombstones where !object.accountData.isEmpty || !object.iv.isEmpty {
            object.accountData = Data()
            object.iv = Data()
            try object.markForUpload()
            ids.append(object.id)
        }
        try writeHeader(header, in: context)
        try checkpoint(.commitCipherMigration)
        try saveChanges(in: context, pendingIDs: ids, changedIDs: ids)
    }

    func applyUpdates(_ updates: [AccountBlobUpdate], replacing originals: [String: AccountRecord], origin: UUID? = nil) throws {
        let context = try context()
        guard !updates.isEmpty else { return }
        let ids = try updateBlobs(updates, in: context, replacing: originals)
        guard !ids.isEmpty else { return }
        try saveChanges(in: context, pendingIDs: ids, changedIDs: ids, origin: origin)
    }

    private func updateBlobs(_ updates: [AccountBlobUpdate], in context: ModelContext,
                             replacing originals: [String: AccountRecord]? = nil) throws -> [String] {
        var ids: [String] = []
        for update in updates {
            guard let object = try fetchAccount(update.id, in: context), !object.tombstone else { continue }
            if let originals, originals[update.id] != object.record { continue }
            object.iv = update.iv
            object.accountData = update.accountData
            object.cipherVersion = update.cipherVersion
            object.modifiedAt = Date()
            try object.markForUpload()
            ids.append(object.id)
        }
        return ids
    }

    func saveChanges(in context: ModelContext, pendingIDs: [String] = [], changedIDs: [String]? = nil, origin: UUID? = nil) throws {
        try context.save()
        accountGeneration &+= 1
        var info: [String: Any] = [:]
        info[Self.changedIDsKey] = changedIDs
        info[Self.originKey] = origin
        NotificationCenter.default.post(name: .vaultStoreDidChange, object: self, userInfo: info)
        notifyPending(pendingIDs)
    }

    func notifyPending(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        NotificationCenter.default.post(name: .vaultPendingAccountsDidChange, object: self,
                                        userInfo: [Self.pendingIDsKey: ids])
    }

    func fetchAccount(_ id: String, in context: ModelContext) throws -> StoredAccount? {
        var descriptor = FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func fetchHeader(in context: ModelContext) throws -> StoredVaultHeader? {
        var descriptor = FetchDescriptor<StoredVaultHeader>()
        descriptor.fetchLimit = 2
        let rows = try context.fetch(descriptor)
        guard let stored = rows.first else { return nil }
        guard rows.count == 1, stored.id == StoredVaultHeader.singletonID else { throw VaultStoreError.unsupportedHeader }
        return stored
    }

    // MARK: Realm migration

    func importLegacy(_ source: LegacyVaultSnapshot) throws {
        guard let diskURL else { throw VaultStoreError.unavailable }
        let context = try context()
        if try hasReceipt(for: source, in: context) {
            _ = try readMigratedVault(for: source, in: context)
            return
        }

        // Old releases may have copied just some rows, or set both flags against an in-memory store.
        // Never overwrite a divergent row/header or mix an unrelated SwiftData vault into this one.
        let existing = try records(in: context)
        let expected = Dictionary(source.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard expected.count == source.rows.count else { throw RealmMigrationError.invalidSource }
        guard existing.allSatisfy({ row in expected[row.id].map { LegacyVaultSnapshot.matches($0, row) } == true }) else {
            throw RealmMigrationError.destinationConflict
        }
        let existingHeader = try header(in: context)
        guard existingHeader == nil || existingHeader == source.header else { throw RealmMigrationError.destinationConflict }

        let existingIDs = Set(existing.map(\.id))
        for row in source.rows where !existingIDs.contains(row.id) {
            context.insert(StoredAccount(row))
        }
        try checkpoint(.copyRows)
        if let header = source.header, existingHeader == nil { try writeHeader(header, in: context) }
        try checkpoint(.copyHeader)
        try context.save()

        let reopened = try Self.open(at: diskURL)
        let verification = ModelContext(reopened)
        try checkpoint(.verifyCopy)
        let actual = try records(in: verification)
        guard actual.count == source.rows.count, Set(actual.map(\.id)) == Set(expected.keys),
              actual.allSatisfy({ row in expected[row.id].map { LegacyVaultSnapshot.matches($0, row) } == true }),
              try header(in: verification) == source.header else { throw RealmMigrationError.verificationFailed }
        verification.insert(StoredRealmMigration(sourceDigest: source.digest))
        try verification.save()
        container = reopened
    }

    private func hasReceipt(for source: LegacyVaultSnapshot, in context: ModelContext) throws -> Bool {
        let receipts = try context.fetch(FetchDescriptor<StoredRealmMigration>())
        guard let receipt = receipts.first else { return false }
        guard receipts.count == 1, receipt.sourceDigest == source.digest else { throw RealmMigrationError.destinationConflict }
        return true
    }

    /// After verification, the app may rewrap the header, reencrypt v1 records or edit accounts.
    private func readMigratedVault(for source: LegacyVaultSnapshot, in context: ModelContext) throws -> (rows: [AccountRecord], header: VaultHeader?) {
        let rows = try records(in: context)
        let ids = Set(rows.map(\.id))
        let currentHeader = try header(in: context)
        guard source.rows.allSatisfy({ ids.contains($0.id) }), source.header == nil || currentHeader != nil else {
            throw RealmMigrationError.verificationFailed
        }
        return (rows, currentHeader)
    }

    /// Decryption runs asynchronously. A sync update may have replaced its input before it finished.
    /// Require the same ciphertext and session header on disk immediately before unlinking the source.
    func deleteLegacyFileIfPending(verifiedLiveRows: [AccountRecord], header: VaultHeader) throws {
        guard let diskURL, defaults.bool(forKey: RealmMigrator.pendingDeleteKey) else { return }
        if let startupError { throw startupError }
        let disk = try Self.open(at: diskURL)
        let verification = ModelContext(disk)
        if let source = try RealmMigrator.snapshot(at: legacyURL) {
            guard try hasReceipt(for: source, in: verification) else { throw RealmMigrationError.verificationFailed }
            try checkpoint(.deleteSource)
            let current = try readMigratedVault(for: source, in: verification)
            let live = current.rows.filter(\.isLive).sorted { $0.id < $1.id }
            let verified = verifiedLiveRows.sorted { $0.id < $1.id }
            guard current.header == header, live.elementsEqual(verified, by: LegacyVaultSnapshot.matches) else {
                throw RealmMigrationError.verificationFailed
            }
            try FileManager.default.removeItem(at: legacyURL)
        } else {
            // A previous attempt can have removed the primary file and failed on a sidecar.
            guard try verification.fetchCount(FetchDescriptor<StoredRealmMigration>()) == 1 else { return }
        }
        for suffix in [".lock", ".note", ".management"] {
            let sidecar = URL(fileURLWithPath: legacyURL.path + suffix)
            if try RealmMigrator.fileExists(at: sidecar) { try FileManager.default.removeItem(at: sidecar) }
        }
        defaults.set(false, forKey: RealmMigrator.pendingDeleteKey)
    }
}

enum AppGroup {
    static let id = "group.com.vladvrublevsky.open2fa"
}
