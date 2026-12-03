import XCTest
import CryptoSwift
@testable import open2fa

@MainActor
final class AccountRepositoryTests: AppTestCase {
    func testAddUpdateDeleteAndImport() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let repo = AccountRepository(storage: env.storage)
        do {
            try repo.importAll([Sample.totp()])
            XCTFail("expected cryptoFailure")
        } catch VaultUnlockError.cryptoFailure {}
        repo.bind(session) {}
        let first = AccountData(name: "b", issuer: "i", secret: Sample.secret, sortOrder: 1)
        let second = AccountData(name: "a", issuer: "i", secret: Data([9]), sortOrder: 0, isFavorite: true)
        try repo.add(first)
        let stored = try XCTUnwrap(env.storage.account(id: first.id))
        XCTAssertEqual(stored.cipherVersion, KDFParams.current.cipherVersion)
        XCTAssertTrue(stored.needsSync)
        XCTAssertNil(stored.accountData.range(of: Sample.secret))
        try repo.add(second)
        XCTAssertEqual(repo.lastAccounts.map(\.name), ["a", "b"])

        var edited = first
        edited.name = "renamed"
        let fields = Data("system".utf8)
        var row = try XCTUnwrap(env.storage.account(id: first.id))
        row.systemFields = fields
        try env.storage.upsert([row])
        try repo.update(edited)
        XCTAssertEqual(try env.storage.account(id: first.id)?.systemFields, fields)

        try repo.delete(id: first.id)
        let tomb = try XCTUnwrap(env.storage.account(id: first.id))
        XCTAssertTrue(tomb.isDeleted)
        XCTAssertEqual(tomb.accountData, Data())
        XCTAssertEqual(tomb.iv, Data())
        try repo.delete(id: "missing")
        XCTAssertEqual(try repo.account(id: second.id)?.name, "a")

        repo.suspendCrypto()
        XCTAssertNil(try repo.account(id: second.id))
        XCTAssertThrowsError(try repo.add(Sample.totp())) { if case VaultUnlockError.cryptoFailure = $0 {} else { XCTFail("\($0)") } }
        XCTAssertThrowsError(try repo.update(second)) { if case VaultUnlockError.cryptoFailure = $0 {} else { XCTFail("\($0)") } }
        XCTAssertThrowsError(try repo.importAll([Sample.hotp()])) { if case VaultUnlockError.cryptoFailure = $0 {} else { XCTFail("\($0)") } }
        repo.resume(session)
        try repo.add(Sample.hotp())
    }

    func testLiveAccountsAndRefresh() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let repo = AccountRepository(storage: env.storage)
        do {
            _ = try await repo.liveAccounts()
            XCTFail("expected cryptoFailure")
        } catch VaultUnlockError.cryptoFailure {}
        repo.bind(session) {}
        try repo.add(Sample.totp(name: "ok"))
        let broken = AccountRecord(id: "bad", iv: Data(repeating: 1, count: 12), accountData: Data(repeating: 2, count: 40),
                                   cipherVersion: KDFParams.current.cipherVersion, isDeleted: false)
        try env.storage.upsert([broken])
        do {
            _ = try await repo.liveAccounts()
            XCTFail("expected incompleteVault")
        } catch VaultUnlockError.incompleteVault {}
        await waitUntil { repo.undecryptableCount == 1 }
        XCTAssertEqual(repo.lastAccounts.map(\.name), ["ok"])
    }

    func testDecryptedAccountWithDifferentIDPreventsVerifiedSnapshot() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let repository = AccountRepository(storage: env.storage)
        repository.bind(session) {}
        let crypto = CryptoService(key: session.dek)
        let payload = try JSONEncoder().encode(Sample.totp())
        let rowID = "different-id"
        let sealed = try crypto.encrypt(plaintext: payload, aad: Data(rowID.utf8))
        try env.storage.upsert([AccountRecord(id: rowID, iv: sealed.iv, accountData: sealed.ciphertext,
                                               cipherVersion: 2, isDeleted: false)])
        let verified = try await repository.refresh()
        XCTAssertNil(verified)
        XCTAssertEqual(repository.undecryptableCount, 1)
        XCTAssertTrue(repository.lastAccounts.isEmpty)
    }

    func testRefreshUpgradesV1() async throws {
        var session = try TestVault.fastSession(storage: env.storage)
        let legacy = Data(repeating: 0x5A, count: 32)
        session.legacyKey = legacy
        let account = Sample.totp(name: "old")
        let iv = [UInt8](repeating: 0x41, count: 16)
        let aes = try AES(key: [UInt8](legacy), blockMode: GCM(iv: iv, mode: .combined), padding: .noPadding)
        let sealed = Data(try aes.encrypt([UInt8](try JSONEncoder().encode(account))))
        let record = AccountRecord(id: account.id, iv: Data(iv), accountData: sealed, cipherVersion: 1, isDeleted: false)
        try env.storage.upsert([record])
        let repo = AccountRepository(storage: env.storage)
        repo.bind(session) {}
        try await repo.refresh()
        XCTAssertEqual(try env.storage.account(id: account.id)?.cipherVersion, KDFParams.current.cipherVersion)
        XCTAssertEqual(repo.lastAccounts.first?.name, "old")
    }

    func testChangeStreamAndClose() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let repo = AccountRepository(storage: env.storage)
        var calls = 0
        repo.bind(session) { calls += 1 }
        try env.storage.upsert([AccountRecord(id: "x", iv: Data([1]), accountData: Data(repeating: 2, count: 32), cipherVersion: 2, isDeleted: false)])
        await waitUntil { calls == 1 }
        let stream = repo.accounts
        try await repo.refresh()
        repo.close()
        try env.storage.upsert([AccountRecord(id: "y", iv: Data([1]), accountData: Data(repeating: 3, count: 32), cipherVersion: 2, isDeleted: false)])
        XCTAssertEqual(calls, 1)
        var snapshots: [[AccountData]] = []
        for await snapshot in stream { snapshots.append(snapshot) }
        XCTAssertFalse(snapshots.isEmpty)
    }
}
