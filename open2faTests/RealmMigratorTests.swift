import XCTest
import RealmSwift
import SwiftData
@testable import open2fa

@MainActor
final class RealmMigratorTests: AppTestCase {
    private let doneKey = "swiftDataMigrationDone"
    private let pendingKey = "realmFilePendingDelete"
    private var realmURL: URL { env.folder.appendingPathComponent("default.realm") }
    private var storeURL: URL { env.folder.appendingPathComponent("destination/vault.store") }

    private let records = [
        AccountRecord(id: "first", iv: Data([1]), accountData: Data([2, 3]), cipherVersion: 1,
                      isDeleted: false, needsSync: true),
        AccountRecord(id: "second", iv: Data([4]), accountData: Data([5, 6]), cipherVersion: 2,
                      isDeleted: false, needsSync: true),
        AccountRecord(id: "tombstone", iv: Data([7]), accountData: Data([8]), cipherVersion: 1,
                      isDeleted: true, needsSync: false)
    ]

    func testMissingRealmOpensEmptyPersistentStore() throws {
        let store = open()
        XCTAssertFalse(store.migrationFailed)
        XCTAssertTrue(try store.accounts().isEmpty)
        XCTAssertNil(try store.vaultHeader())
        XCTAssertFalse(env.defaults.bool(forKey: pendingKey))
    }

    func testCopySurvivesTwoReopensAndCleanup() throws {
        let header = try writeRealm()
        try assertCopied(open(), header: header)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))

        let restarted = open()
        try assertCopied(restarted, header: header)
        try restarted.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
        XCTAssertFalse(FileManager.default.fileExists(atPath: realmURL.path))
        XCTAssertFalse(env.defaults.bool(forKey: pendingKey))
        try assertCopied(open(), header: header)
    }

    func testAppUnlockRetainsRealmUntilEveryLiveRowDecrypts() async throws {
        let session = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let account = Sample.totp()
        let crypto = CryptoService(key: session.dek)
        defer { crypto.wipe() }
        let blob = try VaultService.reencrypted(account, crypto: crypto)
        let readable = AccountRecord(id: blob.id, iv: blob.iv, accountData: blob.accountData,
                                     cipherVersion: blob.cipherVersion, isDeleted: false)
        var damaged = readable
        damaged.accountData[damaged.accountData.startIndex] ^= 0x01
        try writeRealm(header: session.header, rows: [damaged])

        let store = open()
        let app = makeApp(using: store)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(app.codes.undecryptableCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))
        app.lock()
        try await app.unlockWithBiometrics()
        XCTAssertEqual(app.codes.undecryptableCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))
        app.lock()

        try store.upsert([readable])
        let restarted = makeApp(using: open())
        try await restarted.unlockWithBiometrics()
        XCTAssertEqual(restarted.codes.undecryptableCount, 0)
        XCTAssertEqual(restarted.codes.codes.map(\.id), [account.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: realmURL.path))
        XCTAssertFalse(env.defaults.bool(forKey: pendingKey))
        restarted.lock()
    }

    private func makeApp(using storage: VaultStore) -> AppModel {
        let vault = VaultService(keychain: env.keychain, storage: storage, cloud: env.cloud,
                                 biometrics: env.biometrics, cloudEnabled: { false })
        let sync = SyncCoordinator(storage: storage, cloud: env.cloud, syncingEnabled: false)
        let dependencies = Dependencies(vault: vault, storage: storage, keychain: env.keychain, sync: sync,
                                        clock: env.dependencies.clock, cloud: env.cloud, biometrics: env.biometrics,
                                        extensionFolder: env.folder)
        return AppModel(dependencies: dependencies)
    }

    func testOldFlagsCannotDeleteOnlyCopyWhenPersistentContainerFailsToOpen() throws {
        let header = try writeRealm()
        let parent = storeURL.deletingLastPathComponent()
        try Data([42]).write(to: parent)
        setOldFlags()

        let failed = open()
        XCTAssertTrue(failed.migrationFailed)
        XCTAssertThrowsError(try failed.accounts())
        XCTAssertThrowsError(try failed.account(id: "first"))
        XCTAssertThrowsError(try failed.vaultHeader())
        XCTAssertThrowsError(try failed.upsert(records))
        _ = try? failed.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))

        try FileManager.default.removeItem(at: parent)
        let retry = open()
        try assertCopied(retry, header: header)
        try retry.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
        XCTAssertFalse(FileManager.default.fileExists(atPath: realmURL.path))
        try assertCopied(open(), header: header)
    }

    func testRowsFailureRollsBackAndCanBeRetried() throws {
        try assertInterruptedCopy(at: .copyRows, savedRows: false)
    }

    func testHeaderFailureRollsBackRowsAndCanBeRetried() throws {
        try assertInterruptedCopy(at: .copyHeader, savedRows: false)
    }

    func testDiskVerificationFailureKeepsOriginalAndCanBeRetried() throws {
        try assertInterruptedCopy(at: .verifyCopy, savedRows: true)
    }

    func testVerificationDetectsModifiedTombstoneWithUnchangedRowCount() throws {
        let header = try writeRealm()
        let store = open { step in
            guard step == .verifyCopy else { return }
            let schema = VaultStore.schema
            let config = ModelConfiguration(schema: schema, url: self.storeURL, cloudKitDatabase: .none)
            let disk = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(disk)
            let rows = try context.fetch(FetchDescriptor<StoredAccount>())
            let row = try XCTUnwrap(rows.first { $0.id == self.records.last?.id })
            row.tombstone = false
            try context.save()
        }
        XCTAssertTrue(store.migrationFailed)
        XCTAssertFalse(env.defaults.bool(forKey: doneKey))
        _ = try? store.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))
    }

    func testFailedCleanupIsRetriedAfterRestart() throws {
        let header = try writeRealm()
        let first = open { if $0 == .deleteSource { throw TestFailure.interrupted } }
        try assertCopied(first, header: header)
        XCTAssertThrowsError(try first.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header))
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))
        XCTAssertTrue(env.defaults.bool(forKey: pendingKey))

        var edited = records[0]
        edited.accountData = Data([99, 100])
        edited.modifiedAt = Date(timeIntervalSince1970: 1_000)
        try first.upsert([edited])
        let retry = open()
        XCTAssertFalse(retry.migrationFailed)
        XCTAssertEqual(try retry.account(id: edited.id), edited)
        XCTAssertEqual(try retry.vaultHeader(), header)
        let previouslyRead = records.filter(\.isLive)
        XCTAssertThrowsError(try retry.deleteLegacyFileIfPending(verifiedLiveRows: previouslyRead, header: header))
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))
        try retry.deleteLegacyFileIfPending(verifiedLiveRows: [edited, records[1]], header: header)
        XCTAssertFalse(FileManager.default.fileExists(atPath: realmURL.path))
        XCTAssertFalse(env.defaults.bool(forKey: pendingKey))
        let final = open()
        XCTAssertEqual(try final.accounts().sorted { $0.id < $1.id }, [edited, records[1], records[2]])
    }

    func testOldFlagsAndPartialDestinationRecoverMissingRecordsAndHeader() throws {
        let header = try writeRealm()
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try autoreleasepool {
            // Previous releases had only these two models and could save rows before the header.
            let schema = SwiftData.Schema([StoredAccount.self, StoredVaultHeader.self])
            let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
            let previous = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(previous)
            context.insert(StoredAccount(records[0]))
            try context.save()
        }
        setOldFlags()

        let recovered = open()
        try assertCopied(recovered, header: header)
        try recovered.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
        try assertCopied(open(), header: header)
    }

    func testOldFlagsAndConflictingCiphertextKeepBothCopies() throws {
        let header = try writeRealm()
        let otherSource = env.folder.appendingPathComponent("absent.realm")
        var changed = records[0]
        changed.accountData = Data([99])
        let target = VaultStore(inMemory: false, url: storeURL, legacyRealmURL: otherSource, defaults: env.defaults).start()
        try target.upsert([changed, records[1], records[2]])
        setOldFlags()

        let failed = open()
        XCTAssertTrue(failed.migrationFailed)
        _ = try? failed.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))
        let reread = VaultStore(inMemory: false, url: storeURL, legacyRealmURL: otherSource, defaults: env.defaults).start()
        XCTAssertEqual(try reread.account(id: changed.id), changed)
        try autoreleasepool {
            let realm = try Realm(configuration: realmConfiguration)
            let original = try XCTUnwrap(realm.object(ofType: AccountObject.self, forPrimaryKey: changed.id))
            XCTAssertEqual(original.account_data, records[0].accountData)
        }
    }

    func testUnsupportedHeaderRemainsAvailableInOriginalAfterRestart() throws {
        let header = try writeRealm(supportedHeader: false)
        setOldFlags()
        for _ in 0..<2 {
            let store = open()
            XCTAssertTrue(store.migrationFailed)
            XCTAssertThrowsError(try store.vaultHeader())
            _ = try? store.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
            XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path))
        }
        try autoreleasepool {
            let realm = try Realm(configuration: realmConfiguration)
            let stored = try XCTUnwrap(realm.object(ofType: VaultHeaderObject.self, forPrimaryKey: VaultHeaderObject.singletonID))
            XCTAssertEqual(try JSONDecoder().decode(VaultHeader.self, from: stored.payload), header)
            XCTAssertEqual(realm.objects(AccountObject.self).count, records.count)
        }
    }

    private func assertInterruptedCopy(at step: VaultStore.Checkpoint, savedRows: Bool,
                                       file: StaticString = #filePath, line: UInt = #line) throws {
        let header = try writeRealm()
        let failed = open { if $0 == step { throw TestFailure.interrupted } }
        XCTAssertTrue(failed.migrationFailed, file: file, line: line)
        XCTAssertFalse(env.defaults.bool(forKey: doneKey), file: file, line: line)
        XCTAssertFalse(env.defaults.bool(forKey: pendingKey), file: file, line: line)
        _ = try? failed.deleteLegacyFileIfPending(verifiedLiveRows: records.filter(\.isLive), header: header)
        XCTAssertTrue(FileManager.default.fileExists(atPath: realmURL.path), file: file, line: line)
        // Inspect only the destination, without running a retry against the real source.
        let otherSource = env.folder.appendingPathComponent("absent.realm")
        let inspectionDefaults = UserDefaultsService.isolatedSuite(env.suiteName + "-inspect")
        defer { inspectionDefaults.removePersistentDomain(forName: env.suiteName + "-inspect") }
        let disk = VaultStore(inMemory: false, url: storeURL, legacyRealmURL: otherSource, defaults: inspectionDefaults).start()
        if savedRows {
            try assertCopied(disk, header: header, file: file, line: line)
        } else {
            XCTAssertTrue(try disk.accounts().isEmpty, file: file, line: line)
            XCTAssertNil(try disk.vaultHeader(), file: file, line: line)
        }
        try assertCopied(open(), header: header, file: file, line: line)
    }

    private func assertCopied(_ store: VaultStore, header: VaultHeader,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertFalse(store.migrationFailed, file: file, line: line)
        XCTAssertEqual(try store.accounts().sorted { $0.id < $1.id }, records, file: file, line: line)
        XCTAssertEqual(try store.vaultHeader(), header, file: file, line: line)
    }

    private func setOldFlags() {
        env.defaults.set(true, forKey: doneKey)
        env.defaults.set(true, forKey: pendingKey)
    }

    private func open(checkpoint: @escaping (VaultStore.Checkpoint) throws -> Void = { _ in }) -> VaultStore {
        VaultStore(inMemory: false, url: storeURL, legacyRealmURL: realmURL, defaults: env.defaults, checkpoint: checkpoint).start()
    }

    private var realmConfiguration: Realm.Configuration {
        Realm.Configuration(fileURL: realmURL, schemaVersion: 2, objectTypes: [AccountObject.self, VaultHeaderObject.self])
    }

    private func writeRealm(supportedHeader: Bool = true) throws -> VaultHeader {
        var header = try TestVault.fastSession(storage: env.storage).header
        if !supportedHeader { header.formatVersion = VaultHeader.currentFormat + 1 }
        try writeRealm(header: header, rows: records)
        return header
    }

    private func writeRealm(header: VaultHeader, rows: [AccountRecord]) throws {
        let payload = try JSONEncoder().encode(header)
        try autoreleasepool {
            let realm = try Realm(configuration: realmConfiguration)
            try realm.write {
                for record in rows {
                    let object = AccountObject()
                    object.id = record.id
                    object.iv = record.iv
                    object.account_data = record.accountData
                    object.cipherVersion = record.cipherVersion
                    object.isDeleted = record.isDeleted
                    realm.add(object)
                }
                let object = VaultHeaderObject()
                object.payload = payload
                realm.add(object)
            }
        }
    }

    private enum TestFailure: Error { case interrupted }
}
