import XCTest
@testable import open2fa

@MainActor
final class VaultStoreTests: AppTestCase {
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
        XCTAssertEqual(store.accounts().count, 1)
        XCTAssertEqual(store.account(id: "a")?.accountData, Data([9]))
        XCTAssertNil(store.account(id: "missing"))
    }

    func testHeaderAndLiveCiphertext() throws {
        let store = env.storage
        let tombstone = AccountRecord(id: "t", iv: Data(), accountData: Data(), cipherVersion: 2, isDeleted: true)
        try store.upsert([tombstone])
        XCTAssertFalse(store.hasLiveCiphertext())
        let session = try TestVault.fastSession(storage: store)
        XCTAssertEqual(store.vaultHeader(), session.header)
        var next = session.header
        next.revision = 2
        try store.saveVaultHeader(next)
        XCTAssertEqual(store.vaultHeader()?.revision, 2)
        var unsupported = next
        unsupported.formatVersion = 3
        try store.saveVaultHeader(unsupported)
        XCTAssertNil(store.vaultHeader())
        try store.deleteVaultHeader()
        XCTAssertNil(store.vaultHeader())
    }

    func testCommitAndApply() throws {
        let store = env.storage
        let live = sample("live")
        let dead = AccountRecord(id: "dead", iv: Data([1]), accountData: Data([2]), cipherVersion: 1, isDeleted: true)
        try store.upsert([live, dead])
        let header = try TestVault.fastSession(storage: store).header
        let update = AccountBlobUpdate(id: "live", iv: Data([7]), accountData: Data([8]), cipherVersion: 2)
        let posted = XCTNSNotificationExpectation(name: .vaultStoreDidChange, object: store)
        try store.commitMigration(updates: [update, AccountBlobUpdate(id: "nope", iv: Data(), accountData: Data(), cipherVersion: 2)], header: header)
        wait(for: [posted], timeout: 1)
        XCTAssertEqual(store.account(id: "live")?.cipherVersion, 2)
        XCTAssertTrue(store.account(id: "live")?.needsSync ?? false)
        XCTAssertEqual(store.account(id: "dead")?.accountData, Data())
        XCTAssertEqual(store.vaultHeader()?.revision, header.revision)

        var tomb = live
        tomb.isDeleted = true
        try store.upsert([tomb])
        try store.applyUpdates([AccountBlobUpdate(id: "live", iv: Data([1]), accountData: Data([3]), cipherVersion: 2)])
        XCTAssertEqual(store.account(id: "live")?.accountData, Data([2, 3]))
        let fresh = sample("fresh")
        try store.upsert([fresh])
        try store.applyUpdates([AccountBlobUpdate(id: "fresh", iv: Data([4]), accountData: Data([5]), cipherVersion: 2)])
        XCTAssertEqual(store.account(id: "fresh")?.accountData, Data([5]))
        XCTAssertTrue(store.account(id: "fresh")?.needsSync ?? false)
    }

    func testDiskStoreSurvivesAndGarbageNeedsRecovery() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("vault.store")
        let missing = folder.appendingPathComponent("missing.realm")
        let record = sample("disk")
        do {
            let store = VaultStore(inMemory: false, url: url, legacyRealmURL: missing)
            try store.upsert([record])
        }
        let reopened = VaultStore(inMemory: false, url: url, legacyRealmURL: missing)
        XCTAssertEqual(reopened.account(id: "disk")?.accountData, record.accountData)

        let brokenURL = folder.appendingPathComponent("broken.store")
        try Data("not a database".utf8).write(to: brokenURL)
        let broken = VaultStore(inMemory: false, url: brokenURL, legacyRealmURL: missing)
        XCTAssertTrue(broken.migrationFailed)
        let vault = VaultService(keychain: env.keychain, storage: broken, cloud: env.cloud, biometrics: env.biometrics, cloudEnabled: { false })
        do {
            _ = try await vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail("expected needsRecovery")
        } catch VaultUnlockError.needsRecovery {} catch { XCTFail("\(error)") }
    }

    private func sample(_ id: String) -> AccountRecord {
        AccountRecord(id: id, iv: Data([1]), accountData: Data([2, 3]), cipherVersion: 2, isDeleted: false)
    }
}
