import CryptoKit
import Foundation
import RealmSwift

struct LegacyVaultSnapshot {
    let rows: [AccountRecord]
    let header: VaultHeader?
    let digest: Data

    @MainActor
    init(rows: [AccountRecord], headerPayload: Data?) throws {
        self.rows = rows
        self.header = try headerPayload.map { try VaultStore.decodeHeader($0) }

        // Bind the receipt to the logical content of this source. Realm may compact/rewrite
        // its file without changing any record. Length prefixes disambiguate adjacent fields.
        var hash = SHA256()
        func appendNumber(_ value: Int) {
            withUnsafeBytes(of: Int64(value).bigEndian) { hash.update(bufferPointer: $0) }
        }
        func appendField(_ value: Data) {
            appendNumber(value.count)
            hash.update(data: value)
        }
        appendNumber(rows.count)
        for row in rows.sorted(by: { $0.id < $1.id }) {
            appendField(Data(row.id.utf8))
            appendField(row.iv)
            appendField(row.accountData)
            appendNumber(row.cipherVersion)
            appendNumber(row.isDeleted ? 1 : 0)
        }
        appendField(headerPayload ?? Data())
        digest = Data(hash.finalize())
    }

    /// Sync metadata belongs to the destination and can already have been acknowledged by CloudKit.
    static func matches(_ lhs: AccountRecord, _ rhs: AccountRecord) -> Bool {
        lhs.id == rhs.id && lhs.iv == rhs.iv && lhs.accountData == rhs.accountData
            && lhs.cipherVersion == rhs.cipherVersion && lhs.isDeleted == rhs.isDeleted
    }
}

enum RealmMigrator {
    private static let doneKey = "swiftDataMigrationDone"
    static let pendingDeleteKey = "realmFilePendingDelete"

    static var legacyFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("default.realm")
    }

    /// fileExists(atPath:) also returns false when the path cannot be inspected.
    static func fileExists(at url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }

    @MainActor
    static func migrateIfNeeded(into store: VaultStore, fileURL: URL, defaults: UserDefaults) throws {
        if let source = try snapshot(at: fileURL) {
            try store.importLegacy(source)
            defaults.set(true, forKey: pendingDeleteKey)
        }
        defaults.set(true, forKey: doneKey)
    }

    @MainActor
    static func snapshot(at url: URL) throws -> LegacyVaultSnapshot? {
        guard try fileExists(at: url) else { return nil }

        // Opening an older Realm for writing can upgrade its schema or file format. Run that
        // upgrade on a temporary copy so an interrupted migration leaves the original intact.
        if (try? schemaVersionAtURL(url)) == 2,
           let snapshot = try? readRealm(at: url, readOnly: true) {
            return snapshot
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("migration.realm")
        try FileManager.default.copyItem(at: url, to: copy)
        return try readRealm(at: copy, readOnly: false)
    }

    @MainActor
    private static func readRealm(at url: URL, readOnly: Bool) throws -> LegacyVaultSnapshot {
        try autoreleasepool {
            let configuration = Realm.Configuration(
                fileURL: url, readOnly: readOnly, schemaVersion: 2,
                migrationBlock: { migration, old in
                    if old < 1 {
                        migration.enumerateObjects(ofType: "AccountObject") { _, newObject in
                            newObject?["cipherVersion"] = 1
                        }
                    }
                },
                objectTypes: [AccountObject.self, VaultHeaderObject.self]
            )
            let realm = try Realm(configuration: configuration)
            let rows = try realm.objects(AccountObject.self).map { object in
                try VaultStore.checkedRecord(AccountRecord(
                    id: object.id, iv: object.iv, accountData: object.account_data ?? Data(),
                    cipherVersion: object.cipherVersion, isDeleted: object.isDeleted,
                    modifiedAt: .distantPast, needsSync: !object.isDeleted
                ))
            }
            let headers = realm.objects(VaultHeaderObject.self)
            guard headers.count <= 1, headers.first.map({ $0.id == VaultHeaderObject.singletonID }) != false else {
                throw RealmMigrationError.invalidSource
            }
            return try LegacyVaultSnapshot(rows: Array(rows), headerPayload: headers.first?.payload)
        }
    }
}

enum RealmMigrationError: Error {
    case invalidSource
    case destinationConflict
    case verificationFailed
}

/// Names match the on-disk Realm schema. Used only while copying into SwiftData.
final class AccountObject: Object {
    @Persisted(primaryKey: true) var id = ""
    @Persisted var iv = Data()
    @Persisted var account_data: Data?
    @Persisted var cipherVersion = 1
    @Persisted var isDeleted = false
}

final class VaultHeaderObject: Object {
    static let singletonID = "header"
    @Persisted(primaryKey: true) var id = "header"
    @Persisted var payload = Data()
}
