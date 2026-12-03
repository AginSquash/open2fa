import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class SettingsModelTests: AppTestCase {
    func testInitReadsFlagsAndCloud() async throws {
        UserDefaultsService.set(true, forKey: .storageLocalKeychainEnable)
        UserDefaultsService.set(true, for: .hideCodesUntilTap)
        env.cloud.accountStatus = .noAccount
        env.cloud.header = try TestVault.fastSession(storage: VaultStore(inMemory: true)).header
        let settings = try await makeSettings()
        XCTAssertTrue(settings.isEnableLocalKeychain)
        XCTAssertTrue(settings.hideCodesUntilTap)
        XCTAssertFalse(settings.cloudSyncAvailable)
        XCTAssertFalse(settings.isCloudAlreadyUsed)
    }

    func testKeychainToggleRollsBack() async throws {
        let settings = try await makeSettings()
        settings.onChangeLocalKeychain(true)
        XCTAssertNotNil(env.keychain.getKey(context: LAContext()))
        env.keychain.removeKey()
        env.keychain.failWrites = true
        settings.onChangeLocalKeychain(true)
        XCTAssertFalse(settings.isEnableLocalKeychain)
        XCTAssertTrue(settings.showKeychainText)
        settings.onChangeLocalKeychain(true)
        XCTAssertNil(env.keychain.getKey(context: LAContext()))
        env.keychain.failWrites = false
        settings.onChangeLocalKeychain(true)
        settings.onChangeLocalKeychain(false)
        XCTAssertNil(env.keychain.getKey(context: LAContext()))
    }

    func testCloudToggleAndMerge() async throws {
        let local = try await TestVault.realSession(vault: env.vault)
        let settings = try await openSettings(env, session: local)
        settings.onChangeCloudSync(true)
        await waitUntil { !settings.cloudBusy }
        XCTAssertEqual(env.cloud.claimCount, 1)
        XCTAssertTrue(UserDefaultsService.get(key: .cloudSync))
        XCTAssertEqual(try env.storage.cloudBinding()?.accountID, env.cloud.accountID)
        settings.stopCloudSync()

        var foreign = local.header
        foreign.dekCheck = try VaultHeader.makeCheck(dek: Data(repeating: 0x99, count: 32))
        env.cloud.header = foreign
        settings.onChangeCloudSync(true)
        await waitUntil { settings.showCloudChoiceAlert }
        XCTAssertFalse(settings.cloudMergeAllowed)
        XCTAssertFalse(settings.isEnableCloudSync)
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertEqual(try env.storage.vaultHeader(), local.header)
        settings.showCloudChoiceAlert = false

        var newer = local.header
        newer.revision += 1
        newer.authenticate(dek: local.dek)
        env.cloud.header = newer
        settings.onChangeCloudSync(true)
        await waitUntil { settings.showCloudChoiceAlert }
        XCTAssertTrue(settings.cloudMergeAllowed)
        settings.mergeWithCloud()
        await waitUntil { !settings.cloudBusy }
        XCTAssertEqual(try env.storage.vaultHeader(), newer)
        XCTAssertTrue(UserDefaultsService.get(key: .cloudSync))

        settings.stopCloudSync()
        settings.showCloudChoiceAlert = false
        env.cloud.error = Offline()
        settings.onChangeCloudSync(true)
        await waitUntil { !settings.cloudBusy }
        XCTAssertNotNil(settings.cloudErrorMessage)
        XCTAssertFalse(settings.isEnableCloudSync)
        XCTAssertNil(try env.storage.cloudBinding())
    }

    func testUnsignedRemoteRequiresPasswordFromSettings() async throws {
        let local = try await TestVault.realSession(vault: env.vault)
        env.cloud.header = local.header.withoutAuthenticator
        let settings = try await openSettings(env, session: local)
        settings.onChangeCloudSync(true)
        await waitUntil { settings.showCloudChoiceAlert }
        settings.mergeWithCloud()
        await waitUntil { settings.showCloudPassword }
        XCTAssertFalse(UserDefaultsService.get(key: .cloudSync))
        XCTAssertNil(try env.storage.cloudBinding())
        XCTAssertNil(env.cloud.header?.authenticator)
        settings.cloudPassword = "wrong password"
        settings.mergeWithCloud()
        await waitUntil { !settings.cloudBusy }
        XCTAssertNotNil(settings.cloudErrorMessage)
        XCTAssertNil(try env.storage.cloudBinding())
        settings.cloudErrorMessage = nil
        settings.cloudPassword = TestVault.password
        settings.mergeWithCloud()
        await waitUntil { !settings.cloudBusy }
        XCTAssertTrue(UserDefaultsService.get(key: .cloudSync))
        XCTAssertTrue(env.cloud.header?.isAuthentic(dek: local.dek) == true)
        XCTAssertTrue(settings.cloudPassword.isEmpty)
    }

    func testReplaceDeleteAndStop() async throws {
        let local = try await TestVault.realSession(vault: env.vault)
        var foreign = local.header
        foreign.dekCheck = try VaultHeader.makeCheck(dek: Data(repeating: 0xa2, count: 32))
        env.cloud.header = foreign
        let settings = try await openSettings(env, session: local)
        settings.onChangeCloudSync(true)
        await waitUntil { settings.showCloudChoiceAlert }
        settings.replaceCloudAndEnable()
        await waitUntil { !settings.cloudBusy }
        XCTAssertEqual(env.cloud.deleteMetadataCount, 1)
        XCTAssertTrue(settings.isEnableCloudSync)
        XCTAssertEqual(env.cloud.header, local.header)
        settings.deleteRemoteData()
        await waitUntil { !settings.cloudBusy }
        XCTAssertEqual(env.cloud.deleteMetadataCount, 2)
        XCTAssertFalse(UserDefaultsService.get(key: .cloudSync))
        XCTAssertNil(try env.storage.cloudBinding())
    }

    func testSyncStatusAndReminder() async throws {
        UserDefaultsService.set(Date(timeIntervalSince1970: 10), for: .lastCloudSync)
        var settings = try await makeSettings()
        XCTAssertTrue(settings.syncStatusText.contains("10") || !settings.syncStatusText.isEmpty)
        env.cloud.accountStatus = .noAccount
        settings = try await makeSettings()
        XCTAssertFalse(settings.syncStatusText.isEmpty)

        UserDefaultsService.set(true, forKey: .cloudSync)
        settings = try await makeSettings()
        XCTAssertFalse(settings.backupReminder)
        UserDefaultsService.set(false, forKey: .cloudSync)
        UserDefaultsService.set(Date().addingTimeInterval(3600), for: .backupReminderDismissedUntil)
        settings = try await makeSettings()
        XCTAssertFalse(settings.backupReminder)
        UserDefaultsService.set(nil, for: .backupReminderDismissedUntil)
        UserDefaultsService.set(true, forKey: .alreadyInited)
        settings = try await makeSettings()
        XCTAssertTrue(settings.backupReminder)
        UserDefaultsService.set(Date().addingTimeInterval(-15 * 24 * 60 * 60), for: .lastBackup)
        settings = try await makeSettings()
        XCTAssertTrue(settings.backupReminder)
        UserDefaultsService.set(Date().addingTimeInterval(-13 * 24 * 60 * 60), for: .lastBackup)
        settings = try await makeSettings()
        XCTAssertFalse(settings.backupReminder)
        settings.dismissBackupReminder()
        let until = try XCTUnwrap(UserDefaultsService.date(.backupReminderDismissedUntil))
        XCTAssertEqual(until.timeIntervalSinceNow, 14 * 24 * 60 * 60, accuracy: 5)
    }

    func testFilesAndExport() async throws {
        let settings = try await makeSettings()
        settings.setHideCodes(true)
        settings.setWidgetNames(true)
        settings.setAutofill(true)
        XCTAssertTrue(UserDefaultsService.bool(.hideCodesUntilTap))
        XCTAssertTrue(FileManager.default.fileExists(atPath: env.folder.appendingPathComponent("widget.json").path))
        do {
            _ = try await settings.exportBackup(password: "nope")
            XCTFail()
        } catch TransferError.wrongPassword {}

        let exportDeps = makeTestDependencies()
        defer { exportDeps.tearDown() }
        let real = try await TestVault.realSession(vault: exportDeps.vault)
        let app = AppModel(dependencies: exportDeps.dependencies)
        app.installPreviewSession(real)
        try app.editor?.add(name: "one", issuer: "", secret: Sample.secretBase32)
        await app.editor?.pendingReload?.value
        let exported = try await XCTUnwrap(app.settings).exportBackup(password: TestVault.password)
        let opened = try await BackupReader.accounts(from: JSONEncoder().encode(exported.file), password: TestVault.password)
        XCTAssertEqual(opened.count, exported.count)
        XCTAssertNotNil(UserDefaultsService.date(.lastBackup))
        XCTAssertFalse(app.settings?.backupReminder ?? true)

        let broken = AccountRecord(id: "bad", iv: Data(repeating: 1, count: 12), accountData: Data(repeating: 2, count: 40), cipherVersion: 2, isDeleted: false)
        try exportDeps.storage.upsert([broken])
        do {
            _ = try await app.settings?.exportBackup(password: TestVault.password)
            XCTFail()
        } catch VaultUnlockError.incompleteVault {}
    }

    private struct Offline: LocalizedError {
        var errorDescription: String? { "offline" }
    }

    private func makeSettings() async throws -> SettingsModel {
        try await openSettings(env)
    }

    private func openSettings(_ deps: TestDeps, session: VaultSession? = nil) async throws -> SettingsModel {
        let app = AppModel(dependencies: deps.dependencies)
        app.installPreviewSession(try session ?? TestVault.fastSession(storage: deps.storage))
        let settings = try XCTUnwrap(app.settings)
        await settings.startupTask?.value
        return settings
    }
}
