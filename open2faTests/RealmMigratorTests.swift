import XCTest
import RealmSwift
@testable import open2fa

@MainActor
final class RealmMigratorTests: AppTestCase {
    private let doneKey = "swiftDataMigrationDone"
    private let pendingKey = "realmFilePendingDelete"

    func testMissingFileMarksDone() throws {
        let file = env.folder.appendingPathComponent("missing.realm")
        try RealmMigrator.migrateIfNeeded(into: env.storage, fileURL: file, defaults: env.defaults)
        XCTAssertTrue(env.defaults.bool(forKey: doneKey))
        XCTAssertTrue(env.storage.accounts().isEmpty)
    }

    func testCopiesAccountsAndHeader() throws {
        let file = try writeRealm(deleted: true, supportedHeader: true)
        try RealmMigrator.migrateIfNeeded(into: env.storage, fileURL: file, defaults: env.defaults)
        XCTAssertEqual(env.storage.accounts().count, 3)
        let dead = try XCTUnwrap(env.storage.account(id: "dead"))
        XCTAssertFalse(dead.needsSync)
        XCTAssertEqual(dead.modifiedAt, .distantPast)
        XCTAssertTrue(env.storage.accounts().filter { !$0.isDeleted }.allSatisfy(\.needsSync))
        XCTAssertNotNil(env.storage.vaultHeader())
        XCTAssertTrue(env.defaults.bool(forKey: doneKey))
        XCTAssertTrue(env.defaults.bool(forKey: pendingKey))
        let before = env.storage.accounts().count
        try RealmMigrator.migrateIfNeeded(into: env.storage, fileURL: file, defaults: env.defaults)
        XCTAssertEqual(env.storage.accounts().count, before)
    }

    func testUnsupportedHeaderIsSkipped() throws {
        let file = try writeRealm(deleted: false, supportedHeader: false)
        try RealmMigrator.migrateIfNeeded(into: env.storage, fileURL: file, defaults: env.defaults)
        XCTAssertNil(env.storage.vaultHeader())
        XCTAssertEqual(env.storage.accounts().count, 3)
    }

    func testUnmigratedAndDelete() throws {
        let file = env.folder.appendingPathComponent("default.realm")
        try Data("realm".utf8).write(to: file)
        XCTAssertTrue(RealmMigrator.hasUnmigratedFile(fileURL: file, defaults: env.defaults))
        for suffix in [".lock", ".note", ".management"] {
            try Data("x".utf8).write(to: URL(fileURLWithPath: file.path + suffix))
        }
        RealmMigrator.deleteLegacyFileIfPending(fileURL: file, defaults: env.defaults)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        env.defaults.set(true, forKey: pendingKey)
        RealmMigrator.deleteLegacyFileIfPending(fileURL: file, defaults: env.defaults)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".lock"))
        XCTAssertFalse(env.defaults.bool(forKey: pendingKey))
    }

    private func writeRealm(deleted: Bool, supportedHeader: Bool) throws -> URL {
        let file = env.folder.appendingPathComponent("default.realm")
        var header = try TestVault.fastSession(storage: VaultStore(inMemory: true)).header
        if !supportedHeader { header.formatVersion = 3 }
        let payload = try JSONEncoder().encode(header)
        try autoreleasepool {
            let realm = try Realm(configuration: Realm.Configuration(fileURL: file, schemaVersion: 2, objectTypes: [AccountObject.self, VaultHeaderObject.self]))
            try realm.write {
                for index in 0..<2 {
                    let object = AccountObject()
                    object.id = "live-\(index)"
                    object.iv = Data([UInt8(index)])
                    object.account_data = Data([1, 2])
                    object.cipherVersion = 1
                    object.isDeleted = false
                    realm.add(object)
                }
                let object = AccountObject()
                object.id = "dead"
                object.iv = Data([9])
                object.account_data = Data([9])
                object.isDeleted = deleted
                realm.add(object)
                let stored = VaultHeaderObject()
                stored.payload = payload
                realm.add(stored)
            }
        }
        return file
    }
}
