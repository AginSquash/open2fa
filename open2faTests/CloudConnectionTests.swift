import XCTest
@testable import open2fa

@MainActor
final class CloudConnectionTests: AppTestCase {
    func testForeignDeviceWinsEmptyCloudRaceEvenWithLowerRevision() async throws {
        let local = try seed(storage: env.storage, key: 1, revision: 5)
        let otherStore = VaultStore(inMemory: true)
        let winner = try seed(storage: otherStore, key: 2)
        env.cloud.competingClaim = winner.header

        let first = CloudConnection(storage: env.storage, cloud: env.cloud)
        do {
            _ = try await first.connect(session: local)
            XCTFail("foreign winner accepted")
        } catch VaultUnlockError.headerConflict {}
        XCTAssertEqual(env.cloud.claimCount, 1)
        XCTAssertEqual(try env.storage.vaultHeader(), local.header)
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertEqual(env.cloud.header, winner.header)
        XCTAssertEqual(env.cloud.pushCount, 0)
        XCTAssertNotNil(try env.storage.account(id: "saved-1"))

        let second = CloudConnection(storage: otherStore, cloud: env.cloud)
        _ = try await second.connect(session: winner)
        let verified = try await second.verifiedBinding()
        XCTAssertNotNil(verified)
    }

    func testTwoIndependentClientsConnectConcurrentlyWithSameDEK() async throws {
        let secondStore = VaultStore(inMemory: true)
        let first = try seed(storage: env.storage, key: 3)
        let second = try seed(storage: secondStore, key: 3)
        let firstConnection = CloudConnection(storage: env.storage, cloud: env.cloud)
        let secondConnection = CloudConnection(storage: secondStore, cloud: env.cloud)
        async let firstResult = firstConnection.connect(session: first)
        async let secondResult = secondConnection.connect(session: second)
        let (one, two) = try await (firstResult, secondResult)
        XCTAssertEqual(one.header, two.header)
        XCTAssertEqual(one.header, env.cloud.header)
        let binding = try XCTUnwrap(env.storage.cloudBinding())
        XCTAssertEqual(binding, try secondStore.cloudBinding())

        var advanced = one.header
        advanced.revision += 1
        advanced.authenticate(dek: one.dek)
        env.cloud.header = advanced
        let paused = try await firstConnection.verifiedBinding()
        XCTAssertNil(paused)
        let accepted = try await firstConnection.connect(session: one)
        XCTAssertEqual(accepted.header, advanced)
        XCTAssertEqual(try env.storage.cloudBinding()?.stateIdentifier, binding.stateIdentifier)
    }

    func testUnsignedServerHeaderNeedsItsPasswordBeforeUpgrade() async throws {
        let local = try await TestVault.realSession(vault: env.vault)
        env.cloud.header = local.header.withoutAuthenticator
        let connection = CloudConnection(storage: env.storage, cloud: env.cloud)
        do {
            _ = try await connection.connect(session: local)
            XCTFail("unsigned header accepted without password")
        } catch VaultUnlockError.needsPassword {}
        do {
            _ = try await connection.connect(session: local, password: "wrong")
            XCTFail("unsigned header accepted with incorrect password")
        } catch VaultUnlockError.wrongPassword {}
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertEqual(env.cloud.pushCount, 0)

        _ = try await connection.connect(session: local, password: TestVault.password)
        XCTAssertEqual(env.cloud.header, local.header)
        XCTAssertEqual(env.cloud.pushCount, 1)
        let binding = try await connection.verifiedBinding()
        XCTAssertNotNil(binding)
    }

    func testMatchingDEKCheckCannotAuthorizeAnotherUnsignedPasswordWrapping() async throws {
        let local = try await TestVault.realSession(vault: env.vault)
        var foreign = local.header.withoutAuthenticator
        let kek = try await CryptoService.deriveKey(password: TestVault.password, salt: foreign.salt, iterations: foreign.iterations)
        foreign.wrappedDEK = try VaultHeader.makeWrappedDEK(Data(repeating: 7, count: 32), kek: kek)
        env.cloud.header = foreign
        let connection = CloudConnection(storage: env.storage, cloud: env.cloud)
        do {
            _ = try await connection.connect(session: local, password: TestVault.password)
            XCTFail("a copied DEK check authorized a foreign password wrapping")
        } catch VaultUnlockError.headerConflict {}
        XCTAssertEqual(env.cloud.header, foreign)
        XCTAssertNil(try env.storage.cloudBinding())
    }

    func testRestoreRequiresUnchangedCloudHeaderAndPassword() async throws {
        let source = try await TestVault.realSession(vault: env.vault)
        let legacy = source.header.withoutAuthenticator
        env.cloud.header = legacy
        let empty = VaultStore(inMemory: true)
        let restore = CloudConnection(storage: empty, cloud: env.cloud)
        do {
            _ = try await restore.restore(expected: source.header, password: TestVault.password)
            XCTFail("changed header restored")
        } catch VaultUnlockError.headerConflict {}
        do {
            _ = try await restore.restore(expected: legacy, password: "wrong")
            XCTFail("bad recovery password accepted")
        } catch VaultUnlockError.wrongPassword {}
        XCTAssertNil(try empty.vaultHeader())
        XCTAssertNil(try empty.cloudBinding())

        let recovered = try await restore.restore(expected: legacy, password: TestVault.password)
        XCTAssertEqual(recovered.dek, source.dek)
        XCTAssertEqual(try empty.vaultHeader(), env.cloud.header)
        let verified = try await restore.verifiedBinding()
        XCTAssertNotNil(verified)
    }

    func testLockedBindingSurvivesDiskRestartAndStopsForChangedAppleID() async throws {
        let file = env.folder.appendingPathComponent("vault.store")
        let realm = env.folder.appendingPathComponent("missing.realm")
        let local = VaultStore(inMemory: false, url: file, legacyRealmURL: realm, defaults: env.defaults).start()
        let session = try seed(storage: local, key: 4)
        let initial = CloudConnection(storage: local, cloud: env.cloud)
        _ = try await initial.connect(session: session)
        let oldBinding = try XCTUnwrap(local.cloudBinding())

        let reopened = VaultStore(inMemory: false, url: file, legacyRealmURL: realm, defaults: env.defaults).start()
        let locked = CloudConnection(storage: reopened, cloud: env.cloud)
        let afterRestart = try await locked.verifiedBinding()
        XCTAssertEqual(afterRestart, oldBinding)
        env.cloud.error = URLError(.notConnectedToInternet)
        do { _ = try await locked.verifiedBinding(); XCTFail("offline check succeeded") }
        catch VaultUnlockError.cloudUnavailable {}
        XCTAssertEqual(try reopened.vaultHeader(), session.header)
        XCTAssertEqual(try reopened.cloudBinding(), oldBinding)

        env.cloud.error = nil
        env.cloud.accountID = "another-account"
        let afterSwitch = try await locked.verifiedBinding()
        XCTAssertNil(afterSwitch)
        XCTAssertNil(try reopened.cloudBinding())
        _ = try await locked.connect(session: session)
        XCTAssertNotEqual(try reopened.cloudBinding()?.stateIdentifier, oldBinding.stateIdentifier)
    }

    func testOrphanCloudRowsAndUnsupportedHeaderNeverTriggerClaim() async throws {
        let local = try seed(storage: env.storage, key: 5)
        let connection = CloudConnection(storage: env.storage, cloud: env.cloud)
        do {
            _ = try await connection.connect(session: local, allowClaim: false)
            XCTFail("automatic reconnect recreated the missing header")
        } catch VaultUnlockError.headerConflict {}
        env.cloud.hasAccounts = true
        do {
            _ = try await connection.connect(session: local)
            XCTFail("orphaned records treated as an empty cloud")
        } catch VaultUnlockError.headerConflict {}
        XCTAssertNil(env.cloud.header)
        XCTAssertEqual(env.cloud.claimCount, 0)
        var future = local.header
        future.minReaderVersion = VaultHeader.currentFormat + 1
        env.cloud.header = future
        do {
            _ = try await connection.connect(session: local)
            XCTFail("unsupported vault attached")
        } catch VaultUnlockError.needsRecovery {}
        XCTAssertEqual(try env.storage.vaultHeader(), local.header)
        XCTAssertEqual(env.cloud.header, future)
        XCTAssertNil(try env.storage.cloudBinding())
    }

    private func seed(storage: VaultStore, key: UInt8, revision: Int = 1) throws -> VaultSession {
        let dek = Data(repeating: key, count: 32)
        var header = VaultHeader(iterations: VaultService.iterations, salt: Data(repeating: key, count: 16),
                                 wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: Data(repeating: 7, count: 32)),
                                 legacyWrapped: nil, dekCheck: try VaultHeader.makeCheck(dek: dek), revision: revision)
        header.authenticate(dek: dek)
        try storage.saveVaultHeader(header)
        try storage.upsert([AccountRecord(id: "saved-\(key)", iv: Data([1]), accountData: Data([2]),
                                          cipherVersion: 2, isDeleted: false)])
        return VaultSession(dek: dek, legacyKey: nil, header: header)
    }
}
