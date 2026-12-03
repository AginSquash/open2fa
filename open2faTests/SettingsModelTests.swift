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
        XCTAssertTrue(settings.isCloudAlreadyUsed)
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
        let on = makeTestDependencies(cloudEnabled: true)
        defer { on.tearDown() }
        let settings = try await openSettings(on)
        settings.onChangeCloudSync(true)
        await waitUntil { on.cloud.claimCount == 1 }
        XCTAssertTrue(UserDefaultsService.get(key: .cloudSync))
        XCTAssertTrue(settings.isCloudAlreadyUsed)

        var remote = try XCTUnwrap(on.storage.vaultHeader())
        remote.dekCheck = try VaultHeader.makeCheck(dek: Data(repeating: 0x99, count: 32))
        on.cloud.header = remote
        let again = try await openSettings(on)
        again.onChangeCloudSync(true)
        await waitUntil { again.showCloudChoiceAlert }
        XCTAssertFalse(again.cloudMergeAllowed)

        let same = try XCTUnwrap(on.storage.vaultHeader())
        var newer = same
        newer.revision = same.revision + 1
        newer.authenticate(dek: Data(repeating: 0x11, count: 32))
        on.cloud.header = newer
        let merge = try await openSettings(on)
        merge.onChangeCloudSync(true)
        await waitUntil { merge.showCloudChoiceAlert }
        XCTAssertTrue(merge.cloudMergeAllowed)
        merge.mergeWithCloud()
        await waitUntil { (try? on.storage.vaultHeader()?.revision) == newer.revision }

        var older = same
        older.revision = 1
        on.cloud.header = older
        let app = AppModel(dependencies: on.dependencies)
        try on.storage.saveVaultHeader(newer)
        app.installPreviewSession(VaultSession(dek: Data(repeating: 0x11, count: 32), legacyKey: nil, header: newer))
        let push = try XCTUnwrap(app.settings)
        await push.startupTask?.value
        push.onChangeCloudSync(true)
        await waitUntil { push.showCloudChoiceAlert }
        let pushes = on.cloud.pushCount
        push.mergeWithCloud()
        await waitUntil { on.cloud.pushCount == pushes + 1 }

        on.cloud.error = Offline()
        let failed = try await openSettings(on)
        failed.onChangeCloudSync(true)
        await waitUntil { failed.cloudErrorMessage != nil }
    }

    func testReplaceDeleteAndStop() async throws {
        let settings = try await makeSettings()
        UserDefaultsService.set(true, forKey: .cloudSync)
        settings.replaceCloudAndEnable()
        await waitUntil { env.cloud.deleteMetadataCount == 1 && env.cloud.claimCount >= 1 }
        settings.deleteRemoteData()
        await waitUntil { UserDefaultsService.get(key: .cloudSync) == false }
        UserDefaultsService.set(true, forKey: .cloudSync)
        settings.stopCloudSync()
        XCTAssertFalse(UserDefaultsService.get(key: .cloudSync))
        env.cloud.error = Offline()
        settings.deleteRemoteData()
        await waitUntil { settings.cloudErrorMessage != nil }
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

    private func openSettings(_ deps: TestDeps) async throws -> SettingsModel {
        let app = try await TestVault.unlockedApp(env: deps)
        let settings = try XCTUnwrap(app.settings)
        await settings.startupTask?.value
        return settings
    }
}
