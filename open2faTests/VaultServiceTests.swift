import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class VaultServiceTests: AppTestCase {
    func testObsoleteBiometricFlagMustBeRepaired() async throws {
        _ = try await TestVault.realSession(vault: env.vault)
        env.preferences.set(true, forKey: .biometricKeyStored)
        env.preferences.set(true, forKey: .storageLocalKeychainEnable)
        do { _ = try await env.vault.unlockWithBiometrics(); XCTFail() } catch VaultUnlockError.keyNotSaved {}
        XCTAssertFalse(env.preferences.get(key: .biometricKeyStored))
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: false)
        XCTAssertNotNil(try env.keychain.getKey(context: LAContext()))
    }

    func testBiometricCancellationAndReadFailuresPreserveFlagButRevocationPreventsRepair() async throws {
        let session = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        env.biometrics.result = .failure(LAError(.userCancel))
        do { _ = try await env.vault.unlockWithBiometrics(); XCTFail() } catch let error as LAError {
            XCTAssertEqual(error.code, .userCancel)
        }
        XCTAssertTrue(env.preferences.get(key: .biometricKeyStored))
        env.biometrics.result = .success(())
        env.keychain.failReads = true
        do { _ = try await env.vault.unlockWithBiometrics(); XCTFail() } catch KeychainOperationError.read { }
        XCTAssertTrue(env.preferences.get(key: .biometricKeyStored))
        env.keychain.failReads = false
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), session.dek)
        try env.keychain.removeKey()
        env.preferences.set(false, forKey: .storageLocalKeychainEnable)
        let next = try await env.vault.openWithPassword(password: TestVault.password, saveKey: true, enforcePolicy: false)
        XCTAssertEqual(next.quickUnlock, .unchanged)
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
        XCTAssertEqual(next.session.dek, session.dek)
    }

    func testCreationAndStorageCleanupFailureLeavePasswordUsable() async throws {
        env.keychain.failRemovals = true
        let result = try await env.vault.openWithPassword(password: TestVault.password, saveKey: true, enforcePolicy: true)
        XCTAssertEqual(result.quickUnlock, .unavailable)
        XCTAssertNotNil(result.quickUnlock.warning)
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
        XCTAssertFalse(env.preferences.get(key: .storageLocalKeychainEnable))
        env.keychain.failRemovals = false
        let next = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(next.dek, result.session.dek)
    }

    func testState() throws {
        XCTAssertTrue(isUninitialized(env.vault.state()))
        try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        if case .v1 = env.vault.state() {} else { XCTFail("expected v1") }
        try env.keychain.reset()
        _ = try TestVault.fastSession(storage: env.storage)
        if case .v2 = env.vault.state() {} else { XCTFail("expected v2") }
    }

    func testUnreadablePersistentStoreRequiresRecoveryForEveryUnlockPath() async throws {
        let path = env.folder.appendingPathComponent("vault.store")
        let contents = Data("corrupt store".utf8)
        try contents.write(to: path)
        let unreadable = VaultStore(inMemory: false, url: path, legacyRealmURL: env.folder.appendingPathComponent("missing.realm")).start()
        let vault = VaultService(keychain: env.keychain, storage: unreadable, cloud: env.cloud,
                                 biometrics: env.biometrics, cloudEnabled: { true })
        // Old v1 metadata and a saved biometric key must both survive the failed launch.
        try env.keychain.setKVC(kvc: Data([1]))
        let savedKey = Data(repeating: 3, count: 32)
        try env.keychain.setKey(savedKey)
        guard case .needsRecovery = vault.state() else { return XCTFail("expected recovery") }
        do {
            _ = try await vault.unlock(password: "short", saveKey: true, enforcePolicy: true)
            XCTFail("password unlock succeeded")
        } catch VaultUnlockError.needsRecovery {}
        do {
            _ = try await vault.unlockWithBiometrics()
            XCTFail("biometric unlock succeeded")
        } catch VaultUnlockError.needsRecovery {}
        XCTAssertThrowsError(try vault.session(using: LAContext())) { error in
            guard case VaultUnlockError.needsRecovery = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(env.biometrics.calls, 0)
        XCTAssertEqual(env.cloud.claimCount, 0)
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), savedKey)
        XCTAssertTrue(try env.keychain.hasV1Vault)
        XCTAssertEqual(try Data(contentsOf: path), contents)
    }

    func testCreateSaveKey() async throws {
        let saved = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), saved.dek)
        try env.keychain.reset()
        try env.storage.deleteVaultHeader()
        env.preferences.set(false, forKey: .alreadyInited)
        let skipped = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
        XCTAssertEqual(skipped.dek.count, 32)
    }

    func testUnlockDoesNotReplaceStoredKey() async throws {
        let created = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        let other = Data(repeating: 0xAB, count: 32)
        try env.keychain.setKey(other)
        env.preferences.set(true, forKey: .biometricKeyStored)
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: false)
        XCTAssertEqual(try env.keychain.getKey(context: LAContext()), other)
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
        XCTAssertEqual(try on.storage.vaultHeader()?.revision, remote.revision)

        XCTAssertTrue(opened.header.isAuthentic(dek: created.dek))
        await on.vault.legacyCleanupTask?.value
        XCTAssertEqual(on.cloud.header, opened.header)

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

    func testDamagedHeaderRequiresRecoveryForPasswordAndBiometrics() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        let session = try await on.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        var damaged = session.header
        damaged.revision += 1
        try on.storage.saveVaultHeader(damaged)
        on.cloud.header = damaged
        do {
            _ = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail("expected recovery")
        } catch VaultUnlockError.needsRecovery {}
        do {
            _ = try await on.vault.unlockWithBiometrics()
            XCTFail("expected recovery")
        } catch VaultUnlockError.needsRecovery {}
        XCTAssertEqual(try on.storage.vaultHeader(), damaged)
        XCTAssertEqual(on.cloud.pushCount, 0)
        XCTAssertNil(on.vault.legacyCleanupTask)
    }

    func testPasswordUnlockDoesNotReplaceNewerCloudHeaderWhileUpgradingLocalHeader() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        let session = try await TestVault.realSession(vault: on.vault)
        try on.storage.saveVaultHeader(session.header.withoutAuthenticator)
        let remote = try await header(dek: session.dek, password: "new remote password", revision: 2)
        on.cloud.header = remote
        let opened = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        await on.vault.legacyCleanupTask?.value
        XCTAssertEqual(opened.header, session.header)
        XCTAssertEqual(on.cloud.header, remote)
        XCTAssertEqual(on.cloud.pushCount, 0)
    }

    func testDamagedRemoteHeaderIsRejectedDuringPasswordChangeAndMigration() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        let session = try await TestVault.realSession(vault: on.vault)
        var remote = try await header(dek: session.dek, password: "new remote password", revision: 2)
        remote.authenticate(dek: session.dek)
        remote.revision += 1
        on.cloud.header = remote
        do {
            _ = try await on.vault.unlock(password: "new remote password", saveKey: false, enforcePolicy: false)
            XCTFail("expected recovery")
        } catch VaultUnlockError.needsRecovery {}
        XCTAssertEqual(try on.storage.vaultHeader(), session.header)

        try on.storage.deleteVaultHeader()
        try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: "new remote password", accounts: [])
        do {
            _ = try await on.vault.unlock(password: "new remote password", saveKey: false, enforcePolicy: false)
            XCTFail("expected recovery")
        } catch VaultUnlockError.needsRecovery {}
        XCTAssertNil(try on.storage.vaultHeader())
        XCTAssertTrue(try on.keychain.hasV1Vault)
        XCTAssertEqual(on.cloud.header, remote)
    }

    func testLegacyCleanupWaitsForVerifiedCloudRecoveryAndRetries() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        let password = TestVault.password
        try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: password, accounts: [])
        let matching = PublicEncryptData(salt: try XCTUnwrap(on.keychain.getSalt()),
                                         iv_kvc: try XCTUnwrap(on.keychain.getIV_KVC()), kvc: try XCTUnwrap(on.keychain.getKVC()))
        let unrelated = PublicEncryptData(salt: "another vault", iv_kvc: matching.iv_kvc, kvc: Data())
        on.cloud.publicData = [matching, unrelated]
        let session = try await on.vault.unlock(password: password, saveKey: true, enforcePolicy: false)
        await on.vault.legacyCleanupTask?.value
        XCTAssertEqual(on.cloud.publicData, [unrelated])
        XCTAssertEqual(on.preferences.cleanedCloudHeader, session.header.authenticator)

        on.preferences.cleanedCloudHeader = nil
        let initialCount = on.cloud.deleteLegacyCount
        on.cloud.publicData = [matching, unrelated]
        var damaged = session.header
        damaged.revision += 1
        let foreign = try await header(dek: Data(repeating: 3, count: 32), password: password, revision: 2)
        for unavailable in [nil, damaged, foreign] {
            on.cloud.header = unavailable
            _ = try await on.vault.unlockWithBiometrics()
            await on.vault.legacyCleanupTask?.value
            XCTAssertEqual(on.cloud.publicData, [matching, unrelated])
            XCTAssertNil(on.preferences.cleanedCloudHeader)
        }
        on.cloud.header = session.header
        on.cloud.error = URLError(.notConnectedToInternet)
        _ = try await on.vault.unlockWithBiometrics()
        await on.vault.legacyCleanupTask?.value
        XCTAssertNil(on.preferences.cleanedCloudHeader)
        XCTAssertEqual(on.cloud.deleteLegacyCount, initialCount)
        on.cloud.error = nil
        _ = try await on.vault.unlockWithBiometrics()
        await on.vault.legacyCleanupTask?.value
        XCTAssertEqual(on.cloud.publicData, [unrelated])
        XCTAssertEqual(on.cloud.deleteLegacyCount, initialCount + 1)
        XCTAssertEqual(on.preferences.cleanedCloudHeader, session.header.authenticator)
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
        XCTAssertTrue(try on.keychain.hasV1Vault)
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
        XCTAssertEqual(try on.storage.account(id: "bad")?.cipherVersion, 1)

        try on.keychain.saveParams(.current)
        do {
            _ = try await on.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail()
        } catch VaultUnlockError.needsRecovery {}
    }

    func testMigrationWithoutSaveKey() async throws {
        _ = try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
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
        try env.keychain.reset()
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
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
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

        let before = try on.storage.vaultHeader()
        on.cloud.header = try await header(dek: session.dek, password: "other", revision: 99)
        do {
            _ = try await on.vault.changePassword(current: TestVault.password, newPassword: "correct horse battery", session: session)
            XCTFail()
        } catch VaultUnlockError.headerConflict {}
        XCTAssertEqual(try on.storage.vaultHeader(), before)

        on.cloud.header = nil
        on.cloud.error = URLError(.notConnectedToInternet)
        do {
            _ = try await on.vault.changePassword(current: TestVault.password, newPassword: "correct horse battery", session: session)
            XCTFail()
        } catch VaultUnlockError.cloudUnavailable {}
        XCTAssertEqual(try on.storage.vaultHeader(), before)
    }

    func testPasswordChangeRejectsForeignLowerRevisionAndSwitchedCloudAccount() async throws {
        let on = try makeCloud()
        defer { on.tearDown() }
        var session = try await TestVault.realSession(vault: on.vault)
        session.header.revision = 3
        session.header.authenticate(dek: session.dek)
        try on.storage.saveVaultHeader(session.header)
        let connection = CloudConnection(storage: on.storage, cloud: on.cloud)
        _ = try await connection.connect(session: session)
        var foreign = try await header(dek: Data(repeating: 9, count: 32), password: TestVault.password, revision: 1)
        foreign.authenticate(dek: Data(repeating: 9, count: 32))
        on.cloud.header = foreign
        do {
            _ = try await on.vault.changePassword(current: TestVault.password, newPassword: "next secure password", session: session)
            XCTFail("replaced a different vault")
        } catch VaultUnlockError.headerConflict {}
        XCTAssertEqual(on.cloud.header, foreign)
        XCTAssertEqual(try on.storage.vaultHeader(), session.header)
        XCTAssertNil(try on.storage.pendingPasswordChange())

        on.cloud.accountID = "another-account"
        on.cloud.header = session.header
        do {
            _ = try await on.vault.changePassword(current: TestVault.password, newPassword: "next secure password", session: session)
            XCTFail("wrote to another account")
        } catch VaultUnlockError.headerConflict {}
        XCTAssertEqual(on.cloud.header, session.header)
        XCTAssertEqual(on.cloud.pushCount, 0)
    }

    func testCloudPasswordCommitIsRecoveredAfterDiskFailureAndOfflineRestart() async throws {
        let target = env.folder.appendingPathComponent("password.store")
        let realm = env.folder.appendingPathComponent("missing.realm")
        let cloud = env.cloud
        func vault(_ store: VaultStore) -> VaultService {
            VaultService(keychain: env.keychain, storage: store, cloud: cloud, biometrics: env.biometrics, cloudEnabled: { true })
        }
        let password = "new passphrase after interruption"
        let before: VaultSession
        let stored = AccountRecord(id: "unchanged", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false)
        do {
            let store = VaultStore(inMemory: false, url: target, legacyRealmURL: realm, defaults: env.defaults) { point in
                if point == .finishPasswordChange { throw CocoaError(.fileWriteUnknown) }
            }.start()
            let service = vault(store)
            before = try await TestVault.realSession(vault: service)
            _ = try await CloudConnection(storage: store, cloud: cloud).connect(session: before)
            try store.upsert([stored])
            do {
                _ = try await service.changePassword(current: TestVault.password, newPassword: password, session: before)
                XCTFail("failed local commit reported success")
            } catch VaultUnlockError.passwordChangePending {}
            let pending = try XCTUnwrap(store.pendingPasswordChange())
            XCTAssertEqual(pending.previous, before.header)
            XCTAssertEqual(cloud.header, pending.proposed)
            XCTAssertEqual(try store.vaultHeader(), before.header)
        }

        let reopened = VaultStore(inMemory: false, url: target, legacyRealmURL: realm, defaults: env.defaults).start()
        let service = vault(reopened)
        cloud.error = URLError(.notConnectedToInternet)
        let offline = try await service.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(offline.header, before.header)
        XCTAssertNotNil(try reopened.pendingPasswordChange())
        cloud.error = nil

        let after = try await service.unlock(password: password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(after.dek, before.dek)
        XCTAssertEqual(after.header, cloud.header)
        XCTAssertEqual(after.header.revision, before.header.revision + 1)
        XCTAssertEqual(try reopened.vaultHeader(), after.header)
        XCTAssertTrue(try XCTUnwrap(reopened.cloudBinding()).matches(after.header))
        XCTAssertNil(try reopened.pendingPasswordChange())
        XCTAssertEqual(try reopened.account(id: stored.id), stored)
        XCTAssertEqual(cloud.pushCount, 1)
        do {
            _ = try await service.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
            XCTFail("old password still unlocks after reconciliation")
        } catch VaultUnlockError.wrongPassword {}
    }

    func testSignOutKeepsPasswordJournalUntilOriginalCloudAccountReconnects() async throws {
        let local = try await TestVault.realSession(vault: env.vault)
        let connection = CloudConnection(storage: env.storage, cloud: env.cloud)
        _ = try await connection.connect(session: local)
        let binding = try XCTUnwrap(env.storage.cloudBinding())
        var proposed = try await header(dek: local.dek, password: "my new cloud password", revision: local.header.revision + 1)
        proposed.authenticate(dek: local.dek)
        let updated = try CloudBinding(accountID: env.cloud.accountID, dek: local.dek, header: proposed)
        let pending = PendingPasswordChange(previous: local.header, proposed: proposed, binding: binding, updatedBinding: updated)
        try env.storage.beginPasswordChange(pending)
        // The cloud committed the CAS just before a sign-out interrupted its response.
        env.cloud.header = proposed
        connection.invalidate()
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertEqual(try env.storage.pendingPasswordChange(), pending)

        env.cloud.accountID = "another-account"
        env.cloud.header = nil
        do {
            _ = try await connection.connect(session: local)
            XCTFail("published the old account's password change")
        } catch VaultUnlockError.headerConflict {}
        XCTAssertNil(env.cloud.header)
        XCTAssertEqual(try env.storage.vaultHeader(), local.header)
        XCTAssertEqual(try env.storage.pendingPasswordChange(), pending)
        let offline = try await env.vault.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(offline.header, local.header)

        env.cloud.accountID = binding.accountID
        env.cloud.header = proposed
        let restored = try await connection.connect(session: local)
        XCTAssertEqual(restored.header, proposed)
        XCTAssertNil(try env.storage.pendingPasswordChange())
        XCTAssertEqual(try env.storage.cloudBinding(), updated)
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
        let unsigned = await on.vault.refreshHeaderFromCloud(session: live)
        XCTAssertNil(unsigned)
        XCTAssertEqual(try on.storage.vaultHeader(), live.header)
        newer.authenticate(dek: live.dek)
        on.cloud.header = newer
        let refreshed = await on.vault.refreshHeaderFromCloud(session: live)
        XCTAssertEqual(refreshed?.revision, newer.revision)
        XCTAssertEqual(try on.storage.vaultHeader()?.revision, newer.revision)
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
