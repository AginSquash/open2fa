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

    func testLateAcknowledgementsPreserveNewerEditAndDeletionAcrossLaunches() throws {
        let path = env.folder.appendingPathComponent("send-queue.store")
        let realm = env.folder.appendingPathComponent("missing.realm")
        let id: String
        let sent: Int64
        let edited: Int64
        do {
            let store = VaultStore(inMemory: false, url: path, legacyRealmURL: realm, defaults: env.defaults).start()
            let session = try TestVault.fastSession(storage: store)
            let repository = AccountRepository(storage: store)
            repository.resume(session)
            var account = Sample.totp()
            id = account.id
            let queued = XCTNSNotificationExpectation(name: .vaultPendingAccountsDidChange, object: store)
            queued.handler = { notification in
                notification.userInfo?[VaultStore.pendingIDsKey] as? [String] == [id]
            }
            try repository.add(account)
            wait(for: [queued], timeout: 1)
            sent = try XCTUnwrap(store.pendingAccounts().first).localRevision
            account.name = "renamed"
            try repository.update(account)
            edited = try XCTUnwrap(store.account(id: id)).localRevision
            XCTAssertGreaterThan(edited, sent)
            XCTAssertTrue(try store.acknowledge(id: id, sentRevision: sent, systemFields: Data([1])))
            let row = try XCTUnwrap(store.pendingAccounts().first)
            XCTAssertEqual(row.localRevision, edited)
            XCTAssertEqual(row.systemFields, Data([1]))
            XCTAssertEqual(try repository.account(id: id)?.name, "renamed")
            try repository.delete(id: id)
        }

        let store = VaultStore(inMemory: false, url: path, legacyRealmURL: realm, defaults: env.defaults).start()
        let tombstone = try XCTUnwrap(store.pendingAccounts().first)
        XCTAssertTrue(tombstone.isDeleted)
        XCTAssertTrue(tombstone.accountData.isEmpty)
        XCTAssertGreaterThan(tombstone.localRevision, edited)
        XCTAssertTrue(try store.acknowledge(id: id, sentRevision: edited, systemFields: Data([2])))
        XCTAssertTrue(try store.acknowledge(id: id, sentRevision: sent, systemFields: Data([1])))
        XCTAssertEqual(try store.account(id: id)?.systemFields, Data([2]))
        XCTAssertFalse(try store.acknowledge(id: id, sentRevision: tombstone.localRevision, systemFields: Data([3])))
        XCTAssertFalse(try store.acknowledge(id: id, sentRevision: edited, systemFields: Data([2])))
        let restart = VaultStore(inMemory: false, url: path, legacyRealmURL: realm, defaults: env.defaults).start()
        XCTAssertTrue(try restart.pendingAccounts().isEmpty)
        XCTAssertEqual(try restart.account(id: id)?.systemFields, Data([3]))
        XCTAssertEqual(try restart.account(id: id)?.isDeleted, true)
    }

    func testFailedEditKeepsPublishedAccountAndQueue() throws {
        var fail = false
        let store = VaultStore(inMemory: true, defaults: env.defaults) { point in
            if fail, point == .commitEdit { throw CocoaError(.fileWriteOutOfSpace) }
        }.start()
        let repo = AccountRepository(storage: store)
        repo.resume(try TestVault.fastSession(storage: store))
        let account = Sample.hotp()
        try repo.add(account)
        let before = try store.pendingAccounts()
        fail = true
        XCTAssertThrowsError(try repo.modify(id: account.id) { $0.counter += 1 })
        XCTAssertEqual(repo.lastAccounts, [account])
        XCTAssertEqual(try store.pendingAccounts(), before)
    }

    func testFailedBatchDoesNotCreateRowsOrSendObligations() throws {
        let oldest = AccountRecord(id: "old", iv: Data([1]), accountData: Data([2]), cipherVersion: 2,
                                   isDeleted: false, localRevision: .max)
        try env.storage.upsert([oldest])
        let first = AccountRecord(id: "new", iv: Data([3]), accountData: Data([4]), cipherVersion: 2, isDeleted: false)
        XCTAssertThrowsError(try env.storage.saveLocalChanges([first, oldest]))
        XCTAssertNil(try env.storage.account(id: first.id))
        XCTAssertEqual(try env.storage.account(id: oldest.id), oldest)
        XCTAssertTrue(try env.storage.pendingAccounts().isEmpty)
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
        let upgraded = try XCTUnwrap(env.storage.pendingAccounts().first)
        XCTAssertEqual(upgraded.id, account.id)
        XCTAssertEqual(upgraded.cipherVersion, KDFParams.current.cipherVersion)
        XCTAssertGreaterThan(upgraded.localRevision, record.localRevision)
        XCTAssertEqual(repo.lastAccounts.first?.name, "old")
    }

    func testOnlyChangedIDsAreDecryptedOnceAndAcknowledgementsDoNotPublish() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let writer = AccountRepository(storage: env.storage)
        let reader = AccountRepository(storage: env.storage)
        defer { writer.close(); reader.close() }
        var published = 0
        reader.bind(session) { published += 1 }
        writer.bind(session) {}
        let accounts = (0..<32).map { Sample.totp(name: "row-\($0)") }
        try writer.importAll(accounts)
        await waitUntil { published == 1 }
        XCTAssertEqual(reader.lastAccounts.count, accounts.count)
        var writerDecrypts = 0
        var readerDecrypts = 0
        writer.didDecrypt = { writerDecrypts += $0 }
        reader.didDecrypt = { readerDecrypts += $0 }

        var edited = accounts[0]
        edited.name = "renamed"
        try writer.update(edited)
        await waitUntil { published == 2 }
        XCTAssertEqual(reader.lastAccounts.first { $0.id == edited.id }?.name, "renamed")
        XCTAssertEqual(readerDecrypts, 1)
        XCTAssertEqual(writerDecrypts, 0)
        let before = env.storage.accountGeneration
        let sent = try XCTUnwrap(env.storage.account(id: edited.id))
        _ = try env.storage.acknowledge(id: edited.id, sentRevision: sent.localRevision, systemFields: Data([1]))
        XCTAssertEqual(env.storage.accountGeneration, before)

        try writer.delete(id: edited.id)
        await waitUntil { published == 3 }
        XCTAssertEqual(reader.lastAccounts.count, accounts.count - 1)
        XCTAssertEqual(readerDecrypts, 1)
        XCTAssertEqual(writerDecrypts, 0)
    }

    func testObserverAndSnapshotsAreReleasedOnClose() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let repo = AccountRepository(storage: env.storage)
        var calls = 0
        repo.bind(session) { calls += 1 }
        try env.storage.upsert([AccountRecord(id: "x", iv: Data([1]), accountData: Data(repeating: 2, count: 32), cipherVersion: 2, isDeleted: false)])
        await waitUntil { calls == 1 }
        try await repo.refresh()
        repo.close()
        try env.storage.upsert([AccountRecord(id: "y", iv: Data([1]), accountData: Data(repeating: 3, count: 32), cipherVersion: 2, isDeleted: false)])
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(repo.lastAccounts.isEmpty)
        XCTAssertNil(repo.activeSession)
    }
    func testCloseRevokesInFlightRefreshAndPlaintextExport() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let gate = TestGate()
        let repository = AccountRepository(storage: env.storage, afterDecryption: {
            await gate.pause()
        })
        repository.resume(session)
        try repository.add(Sample.totp())
        let refresh = Task { try await repository.refresh() }
        let export = Task { try await repository.liveAccounts() }
        await gate.waitForArrival(count: 2)
        repository.close()
        gate.release()

        let published = try await refresh.value
        XCTAssertNil(published)
        XCTAssertTrue(repository.lastAccounts.isEmpty)
        XCTAssertNil(repository.activeSession)
        do {
            _ = try await export.value
            XCTFail("revoked export returned plaintext")
        } catch AccountEditorError.locked {}
    }

    func testEditDuringDecryptionTriggersAnotherRead() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let gate = TestGate()
        var readCount = 0
        let repository = AccountRepository(storage: env.storage, afterDecryption: {
            readCount += 1
            await gate.pause()
        })
        repository.resume(session)
        var account = Sample.totp()
        try repository.add(account)
        let refresh = Task { try await repository.refresh() }
        await gate.waitForArrival()
        account.name = "updated during decryption"
        try repository.update(account)
        gate.release()
        _ = try await refresh.value
        XCTAssertEqual(readCount, 2)
        XCTAssertEqual(repository.lastAccounts, [account])
        repository.suspendCrypto(retainFor: 60)
        XCTAssertTrue(repository.lastAccounts.isEmpty)
        XCTAssertNil(repository.activeSession)
        XCTAssertTrue(repository.restoreAfterGrace())
        XCTAssertNotNil(repository.activeSession)
        repository.close()
        XCTAssertFalse(repository.restoreAfterGrace())
    }

}
