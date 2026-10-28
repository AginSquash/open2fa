import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class VaultServiceTests: AppTestCase {
    func testState() throws {
        XCTAssertTrue(isUninitialized(env.vault.state()))
        try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        if case .v1 = env.vault.state() {} else { XCTFail("expected v1") }
        env.keychain.reset()
        _ = try TestVault.fastSession(storage: env.storage)
        if case .v2 = env.vault.state() {} else { XCTFail("expected v2") }
    }

    func testCreateSaveKey() async throws {
        let saved = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        XCTAssertEqual(env.keychain.getKey(context: LAContext()), saved.dek)
        env.keychain.reset()
        try env.storage.deleteVaultHeader()
        UserDefaultsService.set(false, forKey: .alreadyInited)
        let skipped = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        XCTAssertNil(env.keychain.getKey(context: LAContext()))
        XCTAssertEqual(skipped.dek.count, 32)
    }

    func testUnlockDoesNotReplaceStoredKey() async throws {
        let created = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        let other = Data(repeating: 0xAB, count: 32)
        try env.keychain.setKey(other)
        UserDefaultsService.set(true, forKey: .biometricKeyStored)
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: false)
        XCTAssertEqual(env.keychain.getKey(context: LAContext()), other)
        XCTAssertNotEqual(other, created.dek)
    }

    func testCloudPasswordChange() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        let created = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        let remote = try await header(dek: created.dek, password: "another password", revision: created.header.revision + 1)
        on.cloud.header = remote
        let opened = try await on.vault.unlock(password: "another password", saveKey: false, enforcePolicy: false)
        XCTAssertEqual(opened.dek, created.dek)
        XCTAssertEqual(on.storage.vaultHeader()?.revision, remote.revision)

        let off = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        env.cloud.header = try await header(dek: off.dek, password: "another password", revision: off.header.revision + 1)
        do {
            _ = try await env.vault.unlock(password: "another password", saveKey: false, enforcePolicy: false)
            XCTFail("cloud is off")
        } catch VaultUnlockError.wrongPassword {}

        on.cloud.header = try await header(dek: Data(repeating: 0xCD, count: 32), password: "third password!!", revision: remote.revision + 2)
        do {
            _ = try await on.vault.unlock(password: "third password!!", saveKey: false, enforcePolicy: false)
            XCTFail("foreign dek")
        } catch VaultUnlockError.wrongPassword {}
    }

    func testV1MigrationClaimsEmptyCloud() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        _ = try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: TestVault.password, accounts: [Sample.totp()])
        _ = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertNotNil(on.cloud.header)
        XCTAssertEqual(on.cloud.claimCount, 1)
    }

    func testV1MigrationAdoptsRemoteDEK() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        let account = Sample.totp()
        _ = try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: TestVault.password, accounts: [account])
        let remoteDEK = Data(repeating: 0x44, count: 32)
        on.cloud.header = try await header(dek: remoteDEK, password: TestVault.password, revision: 3)
        let session = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(session.dek, remoteDEK)
        let stored = try XCTUnwrap(on.storage.account(id: account.id))
        let crypto = CryptoService(key: remoteDEK)
        XCTAssertEqual(AccountData(record: stored, cm: crypto)?.name, account.name)
    }

    func testV1MigrationRejectsForeignPasswordAndOffline() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        _ = try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: TestVault.password, accounts: [])
        on.cloud.header = try await header(dek: Data(repeating: 0x55, count: 32), password: "different password", revision: 2)
        do {
            _ = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail()
        } catch VaultUnlockError.wrongPassword {}
        if case .v1 = on.vault.state() {} else { XCTFail("stays v1") }

        on.cloud.header = nil
        on.cloud.error = URLError(.notConnectedToInternet)
        do {
            _ = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail()
        } catch VaultUnlockError.cloudUnavailable {}
        if case .v1 = on.vault.state() {} else { XCTFail("stays v1") }
        XCTAssertTrue(on.keychain.hasV1Vault)
    }

    func testV1MigrationKeepsBrokenRecordsAndLegacyParams() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        _ = try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: TestVault.password, accounts: [])
        let broken = AccountRecord(id: "bad", iv: Data(repeating: 1, count: 16), accountData: Data(repeating: 2, count: 40), cipherVersion: 1, isDeleted: false)
        try on.storage.upsert([broken])
        do {
            _ = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail()
        } catch VaultUnlockError.incompleteVault {}
        if case .v1 = on.vault.state() {} else { XCTFail("stays v1") }
        XCTAssertEqual(on.storage.account(id: "bad")?.cipherVersion, 1)

        on.keychain.saveParams(.current)
        do {
            _ = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail()
        } catch VaultUnlockError.needsRecovery {}
    }

    func testMigrationWithoutSaveKey() async throws {
        _ = try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertNil(env.keychain.getKey(context: LAContext()))
    }

    func testSessionUsingKey() async throws {
        do {
            _ = try env.vault.session(using: LAContext())
            XCTFail()
        } catch VaultUnlockError.needsRecovery {}
        _ = try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        do {
            _ = try env.vault.session(using: LAContext())
            XCTFail()
        } catch VaultUnlockError.needsPassword {}
        env.keychain.reset()
        let session = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        do {
            _ = try env.vault.session(using: LAContext())
            XCTFail()
        } catch VaultUnlockError.keyNotSaved {}
        try env.keychain.setKey(session.dek)
        let opened = try env.vault.session(using: LAContext())
        XCTAssertEqual(opened.dek, session.dek)
        try env.keychain.setKey(Data(repeating: 0xEE, count: 32))
        do {
            _ = try env.vault.session(using: LAContext())
            XCTFail()
        } catch VaultUnlockError.wrongPassword {}
        XCTAssertNil(env.keychain.getKey(context: LAContext()))
    }

    func testBiometricUnlock() async throws {
        let session = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let opened = try await env.vault.unlockWithBiometrics()
        XCTAssertEqual(opened.dek, session.dek)
        env.biometrics.result = .failure(StubFailure.no)
        do {
            _ = try await env.vault.unlockWithBiometrics()
            XCTFail()
        } catch StubFailure.no {} catch { XCTFail("\(error)") }
    }

    func testVerifyAndChangePassword() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        let session = try await TestVault.realSession(vault: on.vault)
        let matches = await on.vault.verifyPassword(TestVault.password, session: session)
        let mismatches = await on.vault.verifyPassword("wrong password!!", session: session)
        XCTAssertTrue(matches)
        XCTAssertFalse(mismatches)

        let before = on.storage.vaultHeader()
        on.cloud.header = try await header(dek: session.dek, password: "other", revision: 99)
        do {
            _ = try await on.vault.changePassword(current: TestVault.password, newPassword: "correct horse battery", session: session)
            XCTFail()
        } catch VaultUnlockError.headerConflict {}
        XCTAssertEqual(on.storage.vaultHeader(), before)

        on.cloud.header = nil
        on.cloud.error = URLError(.notConnectedToInternet)
        do {
            _ = try await on.vault.changePassword(current: TestVault.password, newPassword: "correct horse battery", session: session)
            XCTFail()
        } catch VaultUnlockError.cloudUnavailable {}
        XCTAssertEqual(on.storage.vaultHeader(), before)
    }

    func testRefreshHeader() async throws {
        let session = try TestVault.fastSession(storage: env.storage)
        let offline = await env.vault.refreshHeaderFromCloud(session: session)
        XCTAssertNil(offline)

        let on = try makeCloud()
        defer { on.tearDown() }
        let live = try TestVault.fastSession(storage: on.storage)
        let same = await on.vault.refreshHeaderFromCloud(session: live)
        XCTAssertNil(same)
        var newer = live.header
        newer.revision += 1
        on.cloud.header = newer
        let refreshed = await on.vault.refreshHeaderFromCloud(session: live)
        XCTAssertEqual(refreshed?.revision, newer.revision)
        XCTAssertEqual(on.storage.vaultHeader()?.revision, newer.revision)
        var foreign = newer
        foreign.revision += 1
        foreign.dekCheck = try VaultHeader.makeCheck(dek: Data(repeating: 0x9, count: 32))
        on.cloud.header = foreign
        let rejected = await on.vault.refreshHeaderFromCloud(session: VaultSession(dek: live.dek, legacyKey: nil, header: newer))
        XCTAssertNil(rejected)
    }

    private func makeCloud() throws -> TestDeps {
        makeTestDependencies(cloud: InMemoryCloudGateway(), biometrics: StubBiometrics(), cloudEnabled: true)
    }

    private func header(dek: Data, password: String, revision: Int) async throws -> VaultHeader {
        let salt = try CryptoService.randomBytes(16)
        let kek = try await CryptoService.deriveKey(password: password, salt: salt, iterations: VaultService.iterations)
        var header = VaultHeader(iterations: VaultService.iterations, salt: salt,
                                 wrappedDEK: try VaultHeader.makeWrappedDEK(dek, kek: kek), legacyWrapped: nil,
                                 dekCheck: try VaultHeader.makeCheck(dek: dek))
        header.revision = revision
        return header
    }

    private func isUninitialized(_ state: VaultState) -> Bool {
        if case .uninitialized = state { return true }
        return false
    }
}

private enum StubFailure: Error { case no }
