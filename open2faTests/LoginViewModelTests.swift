import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class LoginViewModelTests: AppTestCase {
    func testCloudSetupStaysVisibleAndIgnoresOtherChoicesUntilDeleteCompletes() async throws {
        let remote = makeTestDependencies()
        defer { remote.tearDown() }
        env.cloud.header = try await TestVault.realSession(vault: remote.vault).header
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        await waitUntil { login.showCloudLoadedAlert }
        let gate = TestGate()
        env.cloud.replacementHook = { step in
            if step == .clear { await gate.pause() }
        }
        login.deleteCloudData()
        await gate.waitForArrival()
        XCTAssertTrue(login.isUnlocking)
        login.restoreCloudData()
        login.disableCloud()
        XCTAssertTrue(login.showCloudLoadedAlert)
        XCTAssertTrue(login.isFirstRun)
        XCTAssertFalse(login.isLoadedFromCloud)
        gate.release()
        await waitUntil { !login.isUnlocking }
        XCTAssertFalse(login.showCloudLoadedAlert)
        XCTAssertNil(login.errorDiscription)
        XCTAssertNil(try env.storage.cloudReplacement())
        XCTAssertNil(env.cloud.header)
    }

    func testCreationReportsBiometricFailureAfterOpeningSavedVault() async throws {
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        login.isEnableCloudSync = false
        login.isEnablelocalKeychain = true
        login.enteredPassword = TestVault.password
        login.enteredPasswordSecond = TestVault.password
        env.keychain.failWrites = true
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(login.errorDiscription)
        XCTAssertNotNil(app.vaultNotice)
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertNotNil(try env.storage.vaultHeader())
        XCTAssertFalse(env.preferences.get(key: .storageLocalKeychainEnable))
        XCTAssertEqual(app.settings?.isEnableLocalKeychain, false)
    }

    func testRestorationContinuesToReceiveAccountsAfterBiometricWriteFailure() async throws {
        let remote = makeTestDependencies()
        defer { remote.tearDown() }
        let session = try await TestVault.realSession(vault: remote.vault)
        let repo = AccountRepository(storage: remote.storage)
        repo.resume(session)
        let account = Sample.totp()
        try repo.add(account)
        env.cloud.header = session.header
        env.cloud.replacementRows[account.id] = try remote.storage.account(id: account.id)
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        await waitUntil { login.showCloudLoadedAlert }
        login.restoreCloudData()
        login.isEnablelocalKeychain = true
        login.enteredPassword = TestVault.password
        env.keychain.failWrites = true
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(login.errorDiscription)
        XCTAssertNotNil(app.vaultNotice)
        XCTAssertTrue(env.preferences.get(key: .cloudSync))
        XCTAssertEqual(env.dependencies.sync.verified, try env.storage.cloudBinding())
        XCTAssertFalse(env.preferences.get(key: .storageLocalKeychainEnable))
        await waitUntil { app.codes.accountData(id: account.id) != nil }
        app.lock()
        env.keychain.failWrites = false
        let fresh = AppModel(dependencies: env.dependencies)
        try await fresh.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(fresh.codes.accountData.count, 1)
        XCTAssertEqual(fresh.settings?.isEnableLocalKeychain, false)
        fresh.lock()
    }

    func testManualRestoreDistinguishesAbsenceFailureAndRetry() async throws {
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        env.cloud.error = URLError(.notConnectedToInternet)
        let offline = await login.checkCloudForManualRestore()
        XCTAssertEqual(offline, .offline)
        env.cloud.error = nil
        env.cloud.accountStatus = .noAccount
        let absent = await login.checkCloudForManualRestore()
        XCTAssertEqual(absent, .signedOut)
        env.cloud.accountStatus = .available
        let empty = await login.checkCloudForManualRestore()
        XCTAssertEqual(empty, .empty)
        env.cloud.hasAccounts = true
        let damaged = await login.checkCloudForManualRestore()
        XCTAssertEqual(damaged, .damaged)
        let source = makeTestDependencies()
        defer { source.tearDown() }
        env.cloud.header = try await TestVault.realSession(vault: source.vault).header
        let found = await login.checkCloudForManualRestore()
        XCTAssertEqual(found, .found)
        XCTAssertTrue(login.isLoadedFromCloud)
        login.cancelCloudRestore()
        XCTAssertTrue(login.isFirstRun)
        XCTAssertFalse(login.isLoadedFromCloud)
        XCTAssertNil(try env.storage.vaultHeader())
    }

    func testLateRestoreMustRespectBackgroundTimeout() async throws {
        let remote = makeTestDependencies()
        defer { remote.tearDown() }
        env.cloud.header = try await TestVault.realSession(vault: remote.vault).header
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        await waitUntil { login.showCloudLoadedAlert }
        login.restoreCloudData()
        login.isEnablelocalKeychain = false
        login.enteredPassword = TestVault.password
        let gate = TestGate()
        env.cloud.beforeHeaderRead = { await gate.pause() }
        login.loginButtonAction()
        await gate.waitForArrival()
        app.noteScenePhase(.inactive)
        app.noteScenePhase(.background)
        gate.release()
        await waitUntil { !login.isUnlocking }
        (env.dependencies.clock as? ManualClock)?.advance(600)
        app.noteScenePhase(.active)
        XCTAssertNil(app.settings)
        XCTAssertNil(app.editor)
        XCTAssertTrue(app.codes.codes.isEmpty)
        XCTAssertFalse(app.codes.isActive)
        XCTAssertNotEqual(app.phase, .unlocked)
    }

    func testLockedDuringLegacyRestoreDoesNotInstallCredentials() async throws {
        _ = try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        let legacy = PublicEncryptData(salt: try XCTUnwrap(env.keychain.getSalt()), iv_kvc: try XCTUnwrap(env.keychain.getIV_KVC()),
                                       kvc: try XCTUnwrap(env.keychain.getKVC()), params: .legacy)
        try env.keychain.reset()
        env.cloud.publicData = [legacy]
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        await waitUntil { login.showCloudLoadedAlert }
        login.restoreCloudData()
        login.enteredPassword = TestVault.password
        let gate = TestGate()
        env.cloud.beforeHeaderRead = { await gate.pause() }
        login.loginButtonAction()
        await gate.waitForArrival()
        app.lock()
        gate.release()
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(try env.keychain.getKVC())
        XCTAssertNil(try env.storage.vaultHeader())
        XCTAssertFalse(app.codes.isActive)
    }

    func testInitStates() throws {
        try env.keychain.setSalt(salt: "leftover")
        let fresh = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertTrue(fresh.isFirstRun)
        XCTAssertEqual(try env.keychain.getSalt(), "leftover")

        try env.keychain.setSalt(salt: "keep")
        try? env.storage.upsert([AccountRecord(id: "c", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false)])
        let occupied = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertEqual(try env.keychain.getSalt(), "keep")
        XCTAssertTrue(occupied.needsRecovery)
        XCTAssertFalse(occupied.isFirstRun)

        try env.keychain.reset()
        try? TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        let legacy = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertTrue(legacy.isLegacyVault)

        try env.keychain.reset()
        _ = try? TestVault.fastSession(storage: env.storage)
        let v2 = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertFalse(v2.isFirstRun)
        XCTAssertFalse(env.preferences.get(key: .alreadyInited), "screen construction must not write vault state")
    }

    func testBiometryLabelAndButton() {
        let login = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertEqual(login.availableBiometricAuth, "FaceID")
        env.biometrics.biometryType = .none
        let none = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertEqual(none.availableBiometricAuth, "")
        XCTAssertTrue(none.isDisableLoginButton)
        none.enteredPassword = "correct horse battery"
        none.enteredPasswordSecond = "other"
        XCTAssertTrue(none.isDisableLoginButton)
        none.enteredPassword = "short"
        none.enteredPasswordSecond = "short"
        XCTAssertTrue(none.isDisableLoginButton)
        none.enteredPassword = TestVault.password
        none.enteredPasswordSecond = TestVault.password
        XCTAssertFalse(none.isDisableLoginButton)
        none.isUnlocking = true
        XCTAssertTrue(none.isDisableLoginButton)
    }

    func testCreateAndWrongPassword() async throws {
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        login.enteredPassword = TestVault.password
        login.enteredPasswordSecond = TestVault.password
        login.isEnableCloudSync = true
        login.loginButtonAction()
        await waitUntil { app.phase == .unlocked && !login.isUnlocking }
        XCTAssertTrue(env.preferences.get(key: .storageLocalKeychainEnable))
        XCTAssertTrue(env.preferences.get(key: .cloudSync))
        XCTAssertTrue(env.preferences.get(key: .alreadyInited))
        XCTAssertEqual(env.cloud.claimCount, 1)
        XCTAssertEqual(login.enteredPassword, "")

        let locked = AppModel(dependencies: env.dependencies)
        let again = LoginViewModel(app: locked)
        again.enteredPassword = "wrong password!!"
        again.loginButtonAction()
        await waitUntil { again.errorDiscription != nil }
        XCTAssertEqual(again.errorDiscription?.error, .passwordIncorrect)
        XCTAssertFalse(again.isUnlocking)
    }

    func testUpgradeOpensReadableAccountsAndReportsUnreadableOne() async throws {
        let good = Sample.totp()
        _ = try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage,
                                      password: TestVault.password, accounts: [good])
        let damaged = AccountRecord(id: "damaged", iv: Data(repeating: 1, count: 16),
                                    accountData: Data(repeating: 2, count: 40), cipherVersion: 1, isDeleted: false)
        try env.storage.upsert([damaged])
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        login.enteredPassword = TestVault.password
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(login.errorDiscription)
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertEqual(app.codes.codes.map(\.id), [good.id])
        XCTAssertEqual(app.codes.undecryptableCount, 1)
        XCTAssertEqual(try env.storage.account(id: "damaged")?.accountData, damaged.accountData)

        app.lock()
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(app.codes.codes.map(\.id), [good.id])
        XCTAssertEqual(app.codes.undecryptableCount, 1)
    }

    func testOfflineUpgradeContinuesOnlyAfterExplicitChoice() async throws {
        let on = makeTestDependencies(cloud: InMemoryCloudGateway(), biometrics: StubBiometrics(), cloudEnabled: true)
        defer { on.tearDown() }
        let good = Sample.totp()
        _ = try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: TestVault.password, accounts: [good])
        on.preferences.set(true, forKey: .cloudSync)
        on.cloud.error = URLError(.notConnectedToInternet)
        let app = AppModel(dependencies: on.dependencies)
        let login = LoginViewModel(app: app)
        login.enteredPassword = TestVault.password
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertEqual(login.errorDiscription?.error, .cloudUpgrade)
        XCTAssertTrue(login.isLegacyVault)
        XCTAssertNil(try on.storage.vaultHeader())
        XCTAssertTrue(on.preferences.get(key: .cloudSync))

        login.errorDiscription = nil
        login.upgradeWithoutCloud()
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(login.errorDiscription)
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertEqual(app.codes.codes.map(\.id), [good.id])
        // Sync turns off visibly and can be connected again later.
        await waitUntil { !on.preferences.get(key: .cloudSync) }
        XCTAssertFalse(on.preferences.get(key: .cloudSync))
        XCTAssertTrue(on.preferences.get(key: .cloudReconnect))
        XCTAssertNotNil(app.cloudConnectionMessage)

        on.cloud.error = nil
        try await app.connectCloud(password: TestVault.password)
        XCTAssertEqual(on.cloud.header, try on.storage.vaultHeader())
        XCTAssertNotNil(try on.storage.cloudBinding())
    }

    func testUpgradeAsksForPasswordChangedOnAnotherDevice() async throws {
        let on = makeTestDependencies(cloud: InMemoryCloudGateway(), biometrics: StubBiometrics(), cloudEnabled: true)
        defer { on.tearDown() }
        let v1Key = try TestVault.seedV1Vault(keychain: on.keychain, storage: on.storage, password: TestVault.password, accounts: [Sample.totp()])
        let remote = makeTestDependencies()
        defer { remote.tearDown() }
        var header = try await remote.vault.unlock(password: "changed on device A", saveKey: false, enforcePolicy: true)
        header.header.legacyWrapped = try VaultHeader.makeLegacyWrapped(v1Key, dek: header.dek)
        header.header.authenticate(dek: header.dek)
        on.cloud.header = header.header
        let app = AppModel(dependencies: on.dependencies)
        let login = LoginViewModel(app: app)
        login.enteredPassword = TestVault.password
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertEqual(login.errorDiscription?.error, .cloudPasswordChanged)
        login.errorDiscription = nil
        login.enterChangedPassword()
        XCTAssertTrue(login.needsChangedPassword)
        XCTAssertEqual(login.enteredPassword, "")
        login.enteredPassword = "changed on device A"
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(login.errorDiscription)
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertEqual(app.codes.codes.count, 1)
    }

    func testRecoveryAndCloudRestore() async throws {
        env.preferences.set(true, forKey: .alreadyInited)
        let login = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        login.enteredPassword = TestVault.password
        login.loginButtonAction()
        await waitUntil { login.errorDiscription != nil }
        XCTAssertEqual(login.errorDiscription?.error, .needsRecovery)

        env.preferences.set(false, forKey: .alreadyInited)
        let remoteDevice = makeTestDependencies()
        defer { remoteDevice.tearDown() }
        let local = try await TestVault.realSession(vault: remoteDevice.vault)
        env.cloud.header = local.header.withoutAuthenticator
        let app = AppModel(dependencies: env.dependencies)
        let cloud = LoginViewModel(app: app)
        await waitUntil { cloud.showCloudLoadedAlert }
        cloud.restoreCloudData()
        XCTAssertFalse(cloud.isFirstRun)
        XCTAssertFalse(env.preferences.get(key: .cloudSync))
        XCTAssertNil(try env.storage.vaultHeader())
        cloud.enteredPassword = "wrong password"
        cloud.loginButtonAction()
        await waitUntil { !cloud.isUnlocking }
        XCTAssertEqual(cloud.errorDiscription?.error, .passwordIncorrect)
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertNil(try env.storage.vaultHeader())
        cloud.errorDiscription = nil
        cloud.enteredPassword = TestVault.password
        cloud.loginButtonAction()
        await waitUntil { !cloud.isUnlocking }
        XCTAssertNil(cloud.errorDiscription)
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertTrue(env.preferences.get(key: .cloudSync))
        XCTAssertEqual(try env.storage.vaultHeader(), env.cloud.header)
        XCTAssertTrue(env.cloud.header?.isAuthentic(dek: local.dek) == true)
        XCTAssertNotNil(try env.storage.cloudBinding())
    }

    func testLegacyRestoreVerifiesPasswordBeforeSavingKeysOrStartingSync() async throws {
        let v1 = try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        let legacy = PublicEncryptData(salt: try XCTUnwrap(env.keychain.getSalt()), iv_kvc: try XCTUnwrap(env.keychain.getIV_KVC()),
                                       kvc: try XCTUnwrap(env.keychain.getKVC()), params: .legacy)
        try env.keychain.reset()
        env.cloud.publicData = [legacy]
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        await waitUntil { login.showCloudLoadedAlert }
        login.restoreCloudData()
        XCTAssertTrue(login.isLegacyVault)
        XCTAssertNil(try env.keychain.getSalt())
        login.enteredPassword = "wrong password"
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertEqual(login.errorDiscription?.error, .passwordIncorrect)
        XCTAssertNil(try env.keychain.getKVC())
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertEqual(env.cloud.claimCount, 0)
        login.errorDiscription = nil
        login.enteredPassword = TestVault.password
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(login.errorDiscription)
        XCTAssertEqual(app.phase, .unlocked)
        let header = try XCTUnwrap(env.storage.vaultHeader())
        let dek = try XCTUnwrap(env.keychain.getKey(context: LAContext()))
        XCTAssertEqual(header.unwrapLegacyKey(dek: dek), v1)
        XCTAssertNotNil(try env.storage.cloudBinding())
    }

    func testCloudFailureKeepsFirstLocalSessionAvailableOffline() async throws {
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        env.cloud.error = URLError(.notConnectedToInternet)
        login.enteredPassword = TestVault.password
        login.enteredPasswordSecond = TestVault.password
        login.isEnableCloudSync = true
        login.loginButtonAction()
        await waitUntil { !login.isUnlocking }
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertFalse(env.preferences.get(key: .cloudSync))
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertNotNil(app.cloudConnectionMessage)
        app.lock()
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(app.phase, .unlocked)
    }

    func testStaleCloudRestoreCannotReplaceInaccessibleLocalVault() async throws {
        let candidate = try TestVault.fastSession(storage: VaultStore(inMemory: true)).header
        env.cloud.header = candidate
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        await waitUntil { login.showCloudLoadedAlert }
        let existing = AccountRecord(id: "existing", iv: Data([1]), accountData: Data([2]),
                                     cipherVersion: 2, isDeleted: false)
        try env.storage.upsert([existing])

        login.restoreCloudData()
        XCTAssertTrue(login.needsRecovery)
        XCTAssertFalse(login.isFirstRun)
        XCTAssertFalse(login.isLoadedFromCloud)
        XCTAssertFalse(env.preferences.get(key: .cloudSync))
        XCTAssertNil(try env.storage.vaultHeader())
        XCTAssertEqual(try env.storage.account(id: existing.id), existing)
        XCTAssertEqual(env.biometrics.calls, 0)
        XCTAssertEqual(AppModel(dependencies: env.dependencies).phase, .locked)
    }

    func testBiometricLoginAndImport() async throws {
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        env.preferences.set(true, forKey: .alreadyInited)
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        login.tryBiometricAuth()
        await waitUntil { app.phase == .unlocked }
        XCTAssertEqual(env.biometrics.calls, 1)

        try env.keychain.removeKey()
        let missing = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        missing.tryBiometricAuth()
        await waitUntil { missing.errorDiscription?.error == .keyNotSaved }

        try env.keychain.reset()
        try env.storage.deleteVaultHeader()
        try TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        let calls = env.biometrics.calls
        let v1 = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        v1.tryBiometricAuth()
        XCTAssertEqual(env.biometrics.calls, calls)
        XCTAssertTrue(v1.isLegacyVault)

        let first = LoginViewModel(app: AppModel(dependencies: makeTestDependencies().dependencies))
        let before = env.biometrics.calls
        first.tryBiometricAuth()
        XCTAssertEqual(env.biometrics.calls, before)
        first.importHandler(true)
        XCTAssertFalse(first.isFirstRun)
    }

    func testLockedAccountCountCountsOnlyLiveEncryptedRows() throws {
        _ = try TestVault.fastSession(storage: env.storage)
        try env.storage.upsert([
            AccountRecord(id: "live-1", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false),
            AccountRecord(id: "live-2", iv: Data([1]), accountData: Data([3]), cipherVersion: 2, isDeleted: false),
            AccountRecord(id: "tombstone-1", iv: Data(), accountData: Data(), cipherVersion: 2, isDeleted: true)
        ])

        let app = AppModel(dependencies: env.dependencies)
        XCTAssertEqual(app.phase, .locked)
        XCTAssertEqual(app.lockedAccountCount(), 2)

        let login = LoginViewModel(app: app)
        XCTAssertEqual(login.lockedAccountCount, 2)
    }
}
