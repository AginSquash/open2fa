import XCTest
import SwiftData
import CoreData
import SQLite3
@testable import open2fa

@MainActor
final class VaultStoreTests: AppTestCase {
    func testFullDiskIsRecognizedAcrossErrorDomainsWithoutPublishingAnEdit() throws {
        let failures = [
            CocoaError(.fileWriteOutOfSpace) as NSError,
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)),
            NSError(domain: NSSQLiteErrorDomain, code: Int(SQLITE_FULL))
        ]
        for failure in failures {
            let store = VaultStore(inMemory: true) { point in
                guard point == .commitEdit else { return }
                throw NSError(domain: NSCocoaErrorDomain, code: NSPersistentStoreSaveError,
                              userInfo: [NSUnderlyingErrorKey: failure])
            }
            XCTAssertThrowsError(try store.saveLocalChanges([sample("full")], checking: [:])) { error in
                guard case AccountEditorError.notEnoughSpace = error else { return XCTFail("Unexpected error: \(error)") }
            }
            XCTAssertTrue(try store.accounts().isEmpty)
            XCTAssertTrue(try store.pendingAccounts().isEmpty)
        }
    }

    func testAddingAnAccountDoesNotReportAnUnrelatedWriteFailureAsAnEncryptionError() throws {
        let store = VaultStore(inMemory: true) { point in
            if point == .commitEdit { throw CocoaError(.fileWriteNoPermission) }
        }
        let repo = AccountRepository(storage: store)
        repo.resume(try TestVault.fastSession(storage: store))
        let editor = AccountEditorModel(repository: repo, codes: CodesListModel(clock: SystemClock()))
        XCTAssertThrowsError(try editor.add(name: "Test", issuer: "", secret: Sample.secretBase32)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteNoPermission)
        }
        XCTAssertTrue(try store.accounts().isEmpty)
    }

    func testUpsertInsertsAndReplaces() throws {
        let store = env.storage
        let record = sample("a")
        let quiet = expectation(forNotification: .vaultStoreDidChange, object: store)
        quiet.isInverted = true
        try store.upsert([])
        wait(for: [quiet], timeout: 0.2)

        let posted = XCTNSNotificationExpectation(name: .vaultStoreDidChange, object: store)
        try store.upsert([record])
        wait(for: [posted], timeout: 1)
        var changed = record
        changed.accountData = Data([9])
        try store.upsert([changed])
        XCTAssertEqual(try store.accounts().count, 1)
        XCTAssertEqual(try store.account(id: "a")?.accountData, Data([9]))
        XCTAssertNil(try store.account(id: "missing"))
    }

    func testHeaderAndLiveCiphertext() throws {
        let store = env.storage
        let tombstone = AccountRecord(id: "t", iv: Data(), accountData: Data(), cipherVersion: 2, isDeleted: true)
        try store.upsert([tombstone])
        XCTAssertFalse(try store.hasLiveCiphertext())
        let session = try TestVault.fastSession(storage: store)
        XCTAssertEqual(try store.vaultHeader(), session.header)
        var next = session.header
        next.revision = 2
        try store.saveVaultHeader(next)
        XCTAssertEqual(try store.vaultHeader()?.revision, 2)
        try store.deleteVaultHeader()
        XCTAssertNil(try store.vaultHeader())
    }

    func testCommitAndApply() throws {
        let store = env.storage
        let live = sample("live")
        let dead = AccountRecord(id: "dead", iv: Data([1]), accountData: Data([2]), cipherVersion: 1, isDeleted: true)
        try store.upsert([live, dead])
        let header = try TestVault.fastSession(storage: store).header
        let update = AccountBlobUpdate(id: "live", iv: Data([7]), accountData: Data([8]), cipherVersion: 2)
        let posted = XCTNSNotificationExpectation(name: .vaultStoreDidChange, object: store)
        try store.commitMigration(updates: [update], header: header)
        wait(for: [posted], timeout: 1)
        XCTAssertEqual(try store.account(id: "live")?.cipherVersion, 2)
        XCTAssertTrue(try store.account(id: "live")?.needsSync ?? false)
        XCTAssertEqual(try store.account(id: "dead")?.accountData, Data())
        XCTAssertEqual(try store.vaultHeader()?.revision, header.revision)

        var tomb = live
        tomb.isDeleted = true
        try store.upsert([tomb])
        try store.applyUpdates([AccountBlobUpdate(id: "live", iv: Data([1]), accountData: Data([3]), cipherVersion: 2)], replacing: ["live": live])
        XCTAssertEqual(try store.account(id: "live")?.accountData, Data([2, 3]))
        let fresh = sample("fresh")
        try store.upsert([fresh])
        try store.applyUpdates([AccountBlobUpdate(id: "fresh", iv: Data([4]), accountData: Data([5]), cipherVersion: 2)], replacing: ["fresh": fresh])
        XCTAssertEqual(try store.account(id: "fresh")?.accountData, Data([5]))
        XCTAssertTrue(try store.account(id: "fresh")?.needsSync ?? false)
    }

    func testDiskStoreSurvivesAndGarbageNeedsRecovery() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("vault.store")
        let missing = folder.appendingPathComponent("missing.realm")
        let record = sample("disk")
        do {
            let store = VaultStore(inMemory: false, url: url, legacyRealmURL: missing, defaults: env.defaults).start()
            try store.upsert([record])
        }
        let reopened = VaultStore(inMemory: false, url: url, legacyRealmURL: missing, defaults: env.defaults).start()
        XCTAssertEqual(try reopened.account(id: "disk")?.accountData, record.accountData)

        let brokenURL = folder.appendingPathComponent("broken.store")
        try Data("not a database".utf8).write(to: brokenURL)
        let broken = VaultStore(inMemory: false, url: brokenURL, legacyRealmURL: missing, defaults: env.defaults).start()
        XCTAssertTrue(broken.migrationFailed)
        let vault = VaultService(keychain: env.keychain, storage: broken, cloud: env.cloud, biometrics: env.biometrics, cloudEnabled: { false })
        do {
            _ = try await vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail("expected needsRecovery")
        } catch VaultUnlockError.needsRecovery {} catch { XCTFail("\(error)") }
    }

    func testExistingTwoModelSwiftDataStoreRetainsHeaderAndAccount() throws {
        let url = env.folder.appendingPathComponent("previous-release.store")
        let record = sample("previous-account")
        let header = try TestVault.fastSession(storage: env.storage).header
        try autoreleasepool {
            let previousSchema = Schema([StoredAccount.self, StoredVaultHeader.self])
            let config = ModelConfiguration(schema: previousSchema, url: url, cloudKitDatabase: .none)
            let previous = try ModelContainer(for: previousSchema, configurations: [config])
            let context = ModelContext(previous)
            context.insert(StoredAccount(record))
            context.insert(StoredVaultHeader(payload: try JSONEncoder().encode(header)))
            try context.save()
        }
        let absent = env.folder.appendingPathComponent("absent.realm")
        let reopened = VaultStore(inMemory: false, url: url, legacyRealmURL: absent, defaults: env.defaults).start()
        XCTAssertFalse(reopened.migrationFailed)
        XCTAssertEqual(try reopened.accounts(), [record])
        XCTAssertEqual(try reopened.vaultHeader(), header)
    }

    func testReadErrorsAreDistinctFromMissingAccountsAndHeaders() throws {
        var fail: VaultStore.Checkpoint?
        let store = VaultStore(inMemory: true, checkpoint: { step in
            if step == fail { throw CocoaError(.fileReadUnknown) }
        })
        XCTAssertNil(try store.vaultHeader())
        XCTAssertNil(try store.account(id: "absent"))
        try store.upsert([sample("present")])
        _ = try TestVault.fastSession(storage: store)
        fail = .readAccounts
        XCTAssertThrowsError(try store.accounts())
        fail = .readAccount
        XCTAssertThrowsError(try store.account(id: "present"))
        fail = .readHeader
        XCTAssertThrowsError(try store.vaultHeader())
    }

    func testUnsupportedAndMalformedPersistedHeadersRequireRecovery() throws {
        let session = try TestVault.fastSession(storage: env.storage)
        var future = session.header
        future.minReaderVersion = VaultHeader.currentFormat + 1
        let absent = env.folder.appendingPathComponent("absent.realm")
        for (index, payload) in [try JSONEncoder().encode(future), Data([0x00])].enumerated() {
            let url = env.folder.appendingPathComponent("header-\(index).store")
            try autoreleasepool {
                let schema = VaultStore.schema
                let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
                let container = try ModelContainer(for: schema, configurations: [config])
                let context = ModelContext(container)
                context.insert(StoredVaultHeader(payload: payload))
                try context.save()
            }
            let store = VaultStore(inMemory: false, url: url, legacyRealmURL: absent, defaults: env.defaults).start()
            XCTAssertThrowsError(try store.vaultHeader())
        }
    }

    func testUnreadablePersistedAccountsThrowOnIndividualAndListRead() throws {
        var future = sample("future")
        future.cipherVersion = 3
        var empty = sample("empty-ciphertext")
        empty.accountData = Data()
        let absent = env.folder.appendingPathComponent("absent.realm")
        for record in [future, empty] {
            let url = env.folder.appendingPathComponent(record.id + ".store")
            let schema = VaultStore.schema
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            try autoreleasepool {
                let disk = try ModelContainer(for: schema, configurations: [config])
                let context = ModelContext(disk)
                context.insert(StoredAccount(record))
                try context.save()
            }
            let store = VaultStore(inMemory: false, url: url, legacyRealmURL: absent, defaults: env.defaults).start()
            XCTAssertThrowsError(try store.account(id: record.id))
            XCTAssertThrowsError(try store.accounts())
        }
    }

    func testCipherMigrationFailurePreservesRowsAndHeaderAcrossRestart() throws {
        let absent = env.folder.appendingPathComponent("absent.realm")
        let url = env.folder.appendingPathComponent("cipher-migration.store")
        let store = VaultStore(inMemory: false, url: url, legacyRealmURL: absent, defaults: env.defaults, checkpoint: {
            if $0 == .commitCipherMigration { throw CocoaError(.fileWriteUnknown) }
        }).start()
        let v1 = AccountRecord(id: "live", iv: Data([1]), accountData: Data([2]), cipherVersion: 1, isDeleted: false)
        let dead = AccountRecord(id: "dead", iv: Data([3]), accountData: Data([4]), cipherVersion: 1, isDeleted: true)
        try store.upsert([v1, dead])
        let header = try TestVault.fastSession(storage: env.storage).header
        let update = AccountBlobUpdate(id: v1.id, iv: Data([5]), accountData: Data([6]), cipherVersion: 2)
        XCTAssertThrowsError(try store.commitMigration(updates: [update], header: header))
        XCTAssertEqual(try store.account(id: v1.id), v1)
        XCTAssertEqual(try store.account(id: dead.id), dead)
        XCTAssertNil(try store.vaultHeader())

        let retry = VaultStore(inMemory: false, url: url, legacyRealmURL: absent, defaults: env.defaults).start()
        XCTAssertEqual(try retry.account(id: v1.id), v1)
        XCTAssertEqual(try retry.account(id: dead.id), dead)
        XCTAssertNil(try retry.vaultHeader())
        try retry.commitMigration(updates: [update], header: header)
        let completed = VaultStore(inMemory: false, url: url, legacyRealmURL: absent, defaults: env.defaults).start()
        XCTAssertEqual(try completed.account(id: v1.id)?.accountData, update.accountData)
        XCTAssertEqual(try completed.account(id: v1.id)?.cipherVersion, 2)
        XCTAssertEqual(try completed.account(id: dead.id)?.accountData, Data())
        XCTAssertEqual(try completed.vaultHeader(), header)
    }

    func testDelayedLegacyUpgradePreservesEditedAndDeletedRowsAcrossRestart() throws {
        let url = env.folder.appendingPathComponent("legacy-cas.store")
        let realm = env.folder.appendingPathComponent("absent.realm")
        let store = VaultStore(inMemory: false, url: url, legacyRealmURL: realm, defaults: env.defaults).start()
        var first = sample("edited")
        first.cipherVersion = 1
        var second = sample("deleted")
        second.cipherVersion = 1
        try store.upsert([first, second])
        let originals = [first.id: first, second.id: second]
        first.iv = Data([91])
        first.accountData = Data([92])
        second.isDeleted = true
        second.accountData = Data()
        try store.upsert([first, second])
        let delayed = originals.keys.map { AccountBlobUpdate(id: $0, iv: Data([3]), accountData: Data([4]), cipherVersion: 2) }
        try store.applyUpdates(delayed, replacing: originals)
        let restarted = VaultStore(inMemory: false, url: url, legacyRealmURL: realm, defaults: env.defaults).start()
        XCTAssertEqual(try restarted.account(id: first.id), first)
        XCTAssertEqual(try restarted.account(id: second.id), second)
    }

    private func sample(_ id: String) -> AccountRecord {
        AccountRecord(id: id, iv: Data([1]), accountData: Data([2, 3]), cipherVersion: 2, isDeleted: false)
    }
}
