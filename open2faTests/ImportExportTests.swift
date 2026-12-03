import XCTest
@testable import open2fa

@MainActor
final class ImportExportTests: AppTestCase {
    func testMergeAndOnboardingImport() async throws {
        let existing = Sample.totp(name: "old")
        let app = try await TestVault.unlockedApp(env: env, accounts: [existing])
        let extra = Sample.totp(name: "new")
        let file = try await BackupWriter.seal(accounts: [existing, extra], password: TestVault.password)
        let model = ImportViewModel(app: app)
        model.mergeIntoOpenVault = true
        model.enteredPassword = TestVault.password
        await model.importData(try JSONEncoder().encode(file))
        XCTAssertEqual(model.alertObject?.isSuccessful, true)
        XCTAssertTrue(model.alertObject?.message.contains("1") ?? false)
        XCTAssertEqual(app.codes.codes.count, 2)

        let locked = ImportViewModel(app: AppModel(dependencies: env.dependencies))
        locked.mergeIntoOpenVault = true
        locked.enteredPassword = TestVault.password
        await locked.importData(try JSONEncoder().encode(file))
        XCTAssertEqual(locked.alertObject?.isSuccessful, false)

        let fresh = makeTestDependencies()
        defer { fresh.tearDown() }
        let freshApp = AppModel(dependencies: fresh.dependencies)
        let onboarding = ImportViewModel(app: freshApp)
        onboarding.enteredPassword = TestVault.password
        onboarding.isEnableLocalKeyChain = true
        await onboarding.importData(try JSONEncoder().encode(file))
        XCTAssertEqual(freshApp.phase, .unlocked)
        XCTAssertTrue(UserDefaultsService.get(key: .alreadyInited))
        XCTAssertTrue(UserDefaultsService.get(key: .storageLocalKeychainEnable))
    }

    func testLegacyWrongAndFileHandler() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/legacy_codes.o2fa")
        let legacy = try Data(contentsOf: url)
        let model = ImportViewModel(app: AppModel(dependencies: env.dependencies))
        model.enteredPassword = "correct horse battery"
        await model.importData(legacy)
        XCTAssertTrue(model.alertObject?.message.contains("MD5") ?? false)

        model.enteredPassword = "wrong password!!"
        await model.importData(legacy)
        XCTAssertTrue(model.alertObject?.message.contains("Wrong") == true || model.alertObject?.message.isEmpty == false)
        await model.importData(Data("nope".utf8))
        model.fileImportHandler(.failure(URLError(.cannotOpenFile)))
        XCTAssertNotNil(model.alertObject)

        let temp = env.folder.appendingPathComponent("backup.o2fa")
        let file = try await BackupWriter.seal(accounts: [Sample.totp()], password: TestVault.password)
        try JSONEncoder().encode(file).write(to: temp)
        let fresh = makeTestDependencies()
        defer { fresh.tearDown() }
        let importer = ImportViewModel(app: AppModel(dependencies: fresh.dependencies))
        importer.enteredPassword = TestVault.password
        importer.fileImportHandler(.success(temp))
        await waitUntil { importer.alertObject?.isSuccessful == true }
    }

    func testFailedStoreReadReportsErrorWithoutOfferingAnEmptyBackup() async throws {
        var failReads = false
        let store = VaultStore(inMemory: true) { point in
            if failReads, point == .readAccounts { throw CocoaError(.fileReadNoPermission) }
        }
        let vault = VaultService(keychain: env.keychain, storage: store, cloud: env.cloud,
                                 biometrics: env.biometrics, cloudEnabled: { false })
        let dependencies = Dependencies(vault: vault, storage: store, keychain: env.keychain,
                                        sync: SyncCoordinator(storage: store, cloud: env.cloud, syncingEnabled: false),
                                        clock: env.dependencies.clock, cloud: env.cloud, biometrics: env.biometrics,
                                        extensionFolder: env.folder)
        let app = AppModel(dependencies: dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        try app.editor?.add(name: "one", issuer: "", secret: Sample.secretBase32)
        await app.editor?.pendingReload?.value

        failReads = true
        let exporter = ExportViewModel(app: app)
        exporter.passwordEntered = TestVault.password
        exporter.exportButtonAction()
        await waitUntil { exporter.exportResult != nil }
        XCTAssertEqual(exporter.exportResult?.isSuccessful, false)
        XCTAssertFalse(exporter.showExportView)
        XCTAssertNil(exporter.encryptedFile)
        XCTAssertNil(UserDefaultsService.date(.lastBackup))
    }

    func testExport() async throws {
        let locked = ExportViewModel(app: AppModel(dependencies: env.dependencies))
        locked.passwordEntered = TestVault.password
        locked.exportButtonAction()
        XCTAssertFalse(locked.isExporting)

        let session = try await TestVault.realSession(vault: env.vault)
        let app = AppModel(dependencies: env.dependencies)
        app.installPreviewSession(session)
        try app.editor?.add(name: "one", issuer: "", secret: Sample.secretBase32)
        await app.editor?.pendingReload?.value
        let exporter = ExportViewModel(app: app)
        exporter.passwordEntered = "wrong password!!"
        exporter.exportButtonAction()
        await waitUntil { exporter.exportResult != nil }
        XCTAssertFalse(exporter.isExporting)

        exporter.passwordEntered = TestVault.password
        exporter.exportButtonAction()
        await waitUntil { exporter.encryptedFile != nil }
        XCTAssertTrue(exporter.showExportView)
        exporter.exportHandler(.success(env.folder))
        XCTAssertEqual(exporter.passwordEntered, "")
        exporter.exportHandler(.failure(URLError(.cancelled)))
        XCTAssertNotNil(exporter.exportResult)
    }
}
