import Foundation
import RealmSwift

enum RealmMigrator {
    private static let doneKey = "swiftDataMigrationDone"
    private static let pendingDeleteKey = "realmFilePendingDelete"

    static var legacyFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("default.realm")
    }

    /// Realm file is still the only copy. Unlock must not create a new vault over it.
    static func hasUnmigratedFile(fileURL: URL = legacyFileURL, defaults: UserDefaults = UserDefaultsService.defaults) -> Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
            && !defaults.bool(forKey: doneKey)
    }

    @MainActor
    static func migrateIfNeeded(into store: VaultStore, fileURL: URL = legacyFileURL, defaults: UserDefaults = UserDefaultsService.defaults) throws {
        guard !defaults.bool(forKey: doneKey) else { return }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            defaults.set(true, forKey: doneKey)
            return
        }

        let configuration = Realm.Configuration(
            fileURL: fileURL,
            schemaVersion: 2,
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
        let accounts = realm.objects(AccountObject.self).map { object in
            AccountRecord(
                id: object.id,
                iv: Data(object.iv),
                accountData: object.account_data ?? Data(),
                cipherVersion: object.cipherVersion,
                isDeleted: object.isDeleted,
                modifiedAt: .distantPast,
                needsSync: !object.isDeleted
            )
        }
        let headerPayload = realm.object(ofType: VaultHeaderObject.self, forPrimaryKey: VaultHeaderObject.singletonID)?.payload
        let expected = accounts.count

        if !accounts.isEmpty {
            try store.upsert(Array(accounts))
        }
        if let headerPayload, !headerPayload.isEmpty {
            if let header = try? JSONDecoder().decode(VaultHeader.self, from: headerPayload), header.isSupported {
                try store.saveVaultHeader(header)
            }
        }
        guard store.accounts().count == expected else {
            throw RealmMigrationError.countMismatch
        }
        defaults.set(true, forKey: doneKey)
        defaults.set(true, forKey: pendingDeleteKey)
    }

    /// Called after the next successful unlock, once SwiftData has been proven readable.
    static func deleteLegacyFileIfPending(fileURL: URL = legacyFileURL, defaults: UserDefaults = UserDefaultsService.defaults) {
        guard defaults.bool(forKey: pendingDeleteKey) else { return }
        let url = fileURL
        let extras = [
            url,
            URL(fileURLWithPath: url.path + ".lock"),
            URL(fileURLWithPath: url.path + ".note"),
            URL(fileURLWithPath: url.path + ".management")
        ]
        for file in extras {
            try? FileManager.default.removeItem(at: file)
        }
        defaults.set(false, forKey: pendingDeleteKey)
    }
}

enum RealmMigrationError: Error {
    case countMismatch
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
