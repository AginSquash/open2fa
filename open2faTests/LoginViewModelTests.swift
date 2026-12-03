import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class LoginViewModelTests: AppTestCase {
    func testInitStates() {
        env.keychain.setSalt(salt: "leftover")
        let fresh = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertTrue(fresh.isFirstRun)
        XCTAssertNil(env.keychain.getSalt())

        env.keychain.setSalt(salt: "keep")
        try? env.storage.upsert([AccountRecord(id: "c", iv: Data([1]), accountData: Data([2]), cipherVersion: 2, isDeleted: false)])
        let occupied = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertEqual(env.keychain.getSalt(), "keep")
        XCTAssertTrue(occupied.needsRecovery)
        XCTAssertFalse(occupied.isFirstRun)

        env.keychain.reset()
        try? TestVault.seedV1Vault(keychain: env.keychain, storage: env.storage, password: TestVault.password, accounts: [])
        let legacy = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertTrue(legacy.isLegacyVault)

        env.keychain.reset()
        _ = try? TestVault.fastSession(storage: env.storage)
        let v2 = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        XCTAssertFalse(v2.isFirstRun)
        XCTAssertTrue(UserDefaultsService.get(key: .alreadyInited))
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
        await waitUntil { app.phase == .unlocked && login.enteredPassword.isEmpty }
        XCTAssertTrue(UserDefaultsService.get(key: .storageLocalKeychainEnable))
        XCTAssertTrue(UserDefaultsService.get(key: .cloudSync))
        XCTAssertTrue(UserDefaultsService.get(key: .alreadyInited))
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

    func testRecoveryAndCloudRestore() async throws {
        UserDefaultsService.set(true, forKey: .alreadyInited)
        let login = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        login.enteredPassword = TestVault.password
        login.loginButtonAction()
        await waitUntil { login.errorDiscription != nil }
        XCTAssertEqual(login.errorDiscription?.error, .needsRecovery)

        UserDefaultsService.set(false, forKey: .alreadyInited)
        let header = try TestVault.fastSession(storage: VaultStore(inMemory: true)).header
        try env.storage.deleteVaultHeader()
        env.cloud.header = header
        let cloud = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        await waitUntil { cloud.showCloudLoadedAlert }
        cloud.restoreCloudData()
        XCTAssertFalse(cloud.isFirstRun)
        XCTAssertTrue(UserDefaultsService.get(key: .cloudSync))
        XCTAssertNotNil(try env.storage.vaultHeader())

        env.cloud.header = nil
        env.cloud.publicData = [PublicEncryptData(salt: "s", iv_kvc: [1], kvc: Data([2]), params: .legacy)]
        try? env.storage.deleteVaultHeader()
        UserDefaultsService.set(false, forKey: .alreadyInited)
        let legacy = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        await waitUntil { legacy.showCloudLoadedAlert }
        legacy.restoreCloudData()
        XCTAssertTrue(legacy.isLegacyVault)
        XCTAssertEqual(env.keychain.getSalt(), "s")
        legacy.disableCloud()
        XCTAssertFalse(legacy.isEnableCloudSync)
        XCTAssertFalse(legacy.cloudSyncAvailable)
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
        XCTAssertFalse(UserDefaultsService.get(key: .cloudSync))
        XCTAssertNil(try env.storage.vaultHeader())
        XCTAssertEqual(try env.storage.account(id: existing.id), existing)
        XCTAssertEqual(env.biometrics.calls, 0)
        XCTAssertEqual(AppModel(dependencies: env.dependencies).phase, .locked)
    }

    func testBiometricLoginAndImport() async throws {
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        UserDefaultsService.set(true, forKey: .alreadyInited)
        let app = AppModel(dependencies: env.dependencies)
        let login = LoginViewModel(app: app)
        login.tryBiometricAuth()
        await waitUntil { app.phase == .unlocked }
        XCTAssertEqual(env.biometrics.calls, 1)

        env.keychain.removeKey()
        let missing = LoginViewModel(app: AppModel(dependencies: env.dependencies))
        missing.tryBiometricAuth()
        await waitUntil { missing.errorDiscription?.error == .keyNotSaved }

        env.keychain.reset()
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
}
