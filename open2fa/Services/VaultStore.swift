import Foundation
import SwiftData

extension Notification.Name {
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

    init(_ record: AccountRecord) {
        id = record.id
        iv = record.iv
        accountData = record.accountData
        cipherVersion = record.cipherVersion
        tombstone = record.isDeleted
        modifiedAt = record.modifiedAt
        systemFields = record.systemFields
        needsSync = record.needsSync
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

    var record: AccountRecord {
        AccountRecord(id: id, iv: iv, accountData: accountData, cipherVersion: cipherVersion,
                      isDeleted: tombstone, modifiedAt: modifiedAt, systemFields: systemFields, needsSync: needsSync)
    }
}

@Model
final class StoredVaultHeader {
    @Attribute(.unique) var id: String
    var payload: Data

    init(id: String = StoredVaultHeader.singletonID, payload: Data) {
        self.id = id
        self.payload = payload
    }

    static let singletonID = "header"
}

/// SwiftData store. CloudKit sync is explicit (`CKSyncEngine`), not SwiftData's mirroring.
@MainActor
final class VaultStore {
    private let container: ModelContainer?
    private var context: ModelContext? { container?.mainContext }
    let tracksLegacyFile: Bool
    /// Set when the Realm file was present but could not be copied, or the store file would not open.
    private(set) var migrationFailed = false

    init(inMemory: Bool, url: URL? = nil, legacyRealmURL: URL? = nil) {
        self.tracksLegacyFile = !inMemory
        let schema = Schema([StoredAccount.self, StoredVaultHeader.self])
        let configuration: ModelConfiguration
        let storeURL = url ?? Self.storeURL()
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else {
            try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        }
        if let opened = try? ModelContainer(for: schema, configurations: [configuration]) {
            container = opened
        } else {
            // A broken file must not be replaced: unlock reports needsRecovery instead of a new vault.
            migrationFailed = true
            let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            container = try? ModelContainer(for: schema, configurations: [memory])
        }
        if !inMemory {
            Self.protect(storeURL)
            do {
                try RealmMigrator.migrateIfNeeded(into: self, fileURL: legacyRealmURL ?? RealmMigrator.legacyFileURL)
            } catch {
                migrationFailed = true
                _debugPrint("realm migration failed")
            }
        }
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

    func accounts() -> [AccountRecord] {
        guard let context else { return [] }
        return (try? context.fetch(FetchDescriptor<StoredAccount>()))?.map(\.record) ?? []
    }

    func account(id: String) -> AccountRecord? {
        fetchAccount(id)?.record
    }

    func hasLiveCiphertext() -> Bool {
        accounts().contains(where: \.isLive)
    }

    func upsert(_ records: [AccountRecord]) throws {
        guard let context, !records.isEmpty else { return }
        for record in records {
            if let existing = fetchAccount(record.id) {
                existing.fill(record)
            } else {
                context.insert(StoredAccount(record))
            }
        }
        try context.save()
        NotificationCenter.default.post(name: .vaultStoreDidChange, object: self)
    }

    // MARK: Header

    func vaultHeader() -> VaultHeader? {
        guard let object = fetchHeader(),
              let header = try? JSONDecoder().decode(VaultHeader.self, from: object.payload),
              header.isSupported else { return nil }
        return header
    }

    func saveVaultHeader(_ header: VaultHeader) throws {
        guard let context else { throw VaultUnlockError.cryptoFailure }
        let payload = try JSONEncoder().encode(header)
        if let existing = fetchHeader() {
            existing.payload = payload
        } else {
            context.insert(StoredVaultHeader(payload: payload))
        }
        try context.save()
    }

    func deleteVaultHeader() throws {
        guard let context, let existing = fetchHeader() else { return }
        context.delete(existing)
        try context.save()
    }

    /// Records and header in one save, so a crash cannot leave them out of step.
    func commitMigration(updates: [AccountBlobUpdate], header: VaultHeader) throws {
        guard let context else { throw VaultUnlockError.cryptoFailure }
        let payload = try JSONEncoder().encode(header)
        for update in updates {
            guard let object = fetchAccount(update.id) else { continue }
            object.iv = update.iv
            object.accountData = update.accountData
            object.cipherVersion = update.cipherVersion
            object.modifiedAt = Date()
            object.needsSync = true
        }
        let stored = (try? context.fetch(FetchDescriptor<StoredAccount>())) ?? []
        for object in stored where object.tombstone {
            object.accountData = Data()
            object.iv = Data()
        }
        if let existing = fetchHeader() {
            existing.payload = payload
        } else {
            context.insert(StoredVaultHeader(payload: payload))
        }
        try context.save()
        NotificationCenter.default.post(name: .vaultStoreDidChange, object: self)
    }

    func applyUpdates(_ updates: [AccountBlobUpdate]) throws {
        guard let context, !updates.isEmpty else { return }
        for update in updates {
            guard let object = fetchAccount(update.id), !object.tombstone else { continue }
            object.iv = update.iv
            object.accountData = update.accountData
            object.cipherVersion = update.cipherVersion
            object.modifiedAt = Date()
            object.needsSync = true
        }
        try context.save()
        NotificationCenter.default.post(name: .vaultStoreDidChange, object: self)
    }

    private func fetchAccount(_ id: String) -> StoredAccount? {
        guard let context else { return nil }
        var descriptor = FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func fetchHeader() -> StoredVaultHeader? {
        guard let context else { return nil }
        let id = StoredVaultHeader.singletonID
        var descriptor = FetchDescriptor<StoredVaultHeader>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

enum AppGroup {
    static let id = "group.com.vladvrublevsky.open2fa"
}
