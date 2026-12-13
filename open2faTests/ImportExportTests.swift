import XCTest
@testable import open2fa

@MainActor
final class ImportExportTests: AppTestCase {
    func testDamagedForeignRowsAreReported() async throws {
        let app = try await TestVault.unlockedApp(env: env)
        let data = Data(#"{"services":[{"name":"One","secret":"MY======","otp":{"tokenType":"TOTP"}},{"name":"Two","secret":"MY======"}]}"#.utf8)
        let importer = try app.importService(merge: true)
        let preview = try importer.prepare(plaintext: data)
        XCTAssertEqual(preview.preview.added.count, 1)
        XCTAssertEqual(preview.invalidRows, 1)
        XCTAssertEqual(preview.issues, [.init(id: 2, reason: .missingOTP)])
        let invalid = Data(#"{"services":[{"secret":"MY======"}]}"#.utf8)
        XCTAssertThrowsError(try importer.prepare(plaintext: invalid)) { error in
            XCTAssertTrue(error is VaultImport.NoValidRows)
            XCTAssertFalse(error.localizedDescription.contains("MY======"))
        }
        XCTAssertThrowsError(try importer.prepare(plaintext: Data("unrecognized".utf8))) { error in
            guard case TransferError.wrongFormat = error else { return XCTFail("Expected wrong format") }
        }
        XCTAssertTrue(try env.storage.accounts().isEmpty)
        let result = try await importer.commit(preview, confirmedUpdates: [], newVaultPassword: "", saveKey: false)
        XCTAssertEqual(result.added + result.updated + result.skipped, 2)
    }

    func testImportReportsCommittedRowsIfKeychainFails() async throws {
        let app = AppModel(dependencies: env.dependencies)
        let model = ImportViewModel(app: app)
        let file = try await BackupWriter.seal(accounts: [Sample.totp()], password: TestVault.password)
        model.isEnableLocalKeyChain = true
        model.enteredPassword = TestVault.password
        await model.importData(try JSONEncoder().encode(file))
        XCTAssertTrue(model.canConfirm)
        env.keychain.failWrites = true
        defer { env.keychain.failWrites = false }
        await model.confirmImport()
        XCTAssertNotNil(try env.storage.vaultHeader())
        XCTAssertEqual(try env.storage.accounts().count, 1)
        XCTAssertTrue(model.alertObject?.isSuccessful == true, "Import reported failure after committing the only account")
        XCTAssertFalse(model.canConfirm)
        XCTAssertTrue(model.alertObject?.message.contains("1") == true)
        XCTAssertEqual(app.vaultNotice, model.alertObject?.message)
        XCTAssertFalse(env.preferences.get(key: .storageLocalKeychainEnable))
        env.keychain.failWrites = false
        app.lock()
        let next = AppModel(dependencies: env.dependencies)
        try await next.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(next.codes.accountData.count, 1)
        XCTAssertEqual(next.settings?.isEnableLocalKeychain, false)
        next.settings?.onChangeLocalKeychain(true)
        XCTAssertTrue(env.preferences.get(key: .biometricKeyStored))
        next.lock()
        try await next.unlockWithBiometrics()
        XCTAssertEqual(next.codes.accountData.count, 1)
    }

    func testChoiceRecomputesCountsAndRetainsOtherSecret() async throws {
        let local = Sample.totp()
        let app = try await TestVault.unlockedApp(env: env, accounts: [local])
        var replacement = local
        replacement.secret = Sample.rfcSecret
        let separate = Sample.totp()
        let file = try await BackupWriter.seal(accounts: [separate, replacement], password: TestVault.password)
        let model = ImportViewModel(app: app)
        model.mergeIntoOpenVault = true
        model.enteredPassword = TestVault.password
        await model.importData(try JSONEncoder().encode(file))
        XCTAssertEqual(model.pendingPreview?.plan.omitted, 2)
        model.selectedUpdates = [local.id]
        XCTAssertEqual(model.pendingPreview?.added.map(\.id), [separate.id])
        XCTAssertEqual(model.pendingPreview?.plan.omitted, 0)
        model.selectedUpdates = []
        XCTAssertEqual(model.pendingPreview?.added.count, 0)
        model.selectedUpdates = [local.id]
        await model.confirmImport()
        XCTAssertTrue(model.alertObject?.isSuccessful == true)
        XCTAssertEqual(app.codes.accountData.count, 2)
        XCTAssertEqual(app.codes.accountData(id: separate.id)?.secret, local.secret)
    }

    func testInterruptedMergeRetriesOnceAcrossDiskRestart() throws {
        let path = env.folder.appendingPathComponent("retry.store")
        func open(fail: Bool) -> VaultStore {
            VaultStore(inMemory: false, url: path, legacyRealmURL: env.folder.appendingPathComponent("absent.realm"),
                       defaults: env.defaults) { point in
                if fail && point == .commitImport { throw CocoaError(.fileWriteOutOfSpace) }
            }.start()
        }
        let first = open(fail: true)
        let session = try TestVault.fastSession(storage: first)
        let repo = AccountRepository(storage: first)
        repo.resume(session)
        let items = [Sample.hotp(), Sample.totp()]
        XCTAssertThrowsError(try repo.commitImport(repo.previewImport(items), confirmedUpdates: []))
        let retry = AccountRepository(storage: open(fail: false))
        retry.resume(session)
        let full = try retry.previewImport(items)
        XCTAssertEqual(full.added.count, 2)
        try retry.commitImport(full, confirmedUpdates: [])
        let last = AccountRepository(storage: open(fail: false))
        last.resume(session)
        let repeated = try last.previewImport(items)
        XCTAssertTrue(repeated.added.isEmpty)
        XCTAssertTrue(repeated.plan.updates.isEmpty)
        XCTAssertEqual(repeated.skipped, 2)
    }

    func testReplacingSecretMustNotDiscardUniqueIncomingRow() async throws {
        let local = Sample.totp()
        var updated = local
        updated.secret = Sample.rfcSecret
        let separate = Sample.totp()
        let app = try await TestVault.unlockedApp(env: env, accounts: [local])
        let editor = try XCTUnwrap(app.editor)
        let plan = try editor.previewImport([updated, separate])
        try editor.commitImport(plan, confirmedUpdates: [local.id])
        XCTAssertEqual(app.codes.accountData.count, 2)
        XCTAssertTrue(app.codes.accountData.contains { $0.secret == local.secret })
    }

    func testBackupPasswordEditMustInvalidatePreview() async throws {
        let app = AppModel(dependencies: env.dependencies)
        let model = ImportViewModel(app: app)
        let file = try await BackupWriter.seal(accounts: [Sample.totp()], password: TestVault.password)
        model.isEnableLocalKeyChain = false
        model.enteredPassword = TestVault.password
        await model.importData(try JSONEncoder().encode(file))
        XCTAssertTrue(model.canConfirm)
        model.enteredPassword = "another unintended password"
        await model.confirmImport()
        XCTAssertFalse(model.canConfirm)
        XCTAssertNil(model.pendingPreview)
        XCTAssertNil(try env.storage.vaultHeader())
        XCTAssertTrue(try env.storage.accounts().isEmpty)
    }

    func testPasswordChangeWhileReadingCannotResurrectOldPreview() async throws {
        let gate = TestGate()
        let model = ImportViewModel(app: AppModel(dependencies: env.dependencies)) { await gate.pause() }
        let file = try await BackupWriter.seal(accounts: [Sample.totp()], password: TestVault.password)
        model.enteredPassword = TestVault.password
        let data = try JSONEncoder().encode(file)
        let task = Task { await model.importData(data) }
        await gate.waitForArrival()
        model.enteredPassword = "another password"
        model.enteredPassword = TestVault.password
        gate.release()
        await task.value
        XCTAssertNil(model.pendingPreview)
        XCTAssertFalse(model.canConfirm)
    }

    func testSelectingTwoFASFilePreviewsAndImportsWithoutBackupPassword() async throws {
        let app = try await TestVault.unlockedApp(env: env)
        let model = ImportViewModel(app: app)
        model.mergeIntoOpenVault = true
        let url = env.folder.appendingPathComponent("accounts.2fas")
        let json = #"{"services":[{"secret":"MY======","name":"Account","otp":{"issuer":"Example","tokenType":"TOTP"}}]}"#
        try Data(json.utf8).write(to: url)
        XCTAssertTrue(ForeignBackup.fileTypes.contains { $0.preferredFilenameExtension == "2fas" })
        model.fileImportHandler(.success(url))
        await waitUntil { model.pendingPreview != nil || model.alertObject != nil }
        XCTAssertNotNil(model.pendingPreview)
        XCTAssertTrue(try env.storage.accounts().isEmpty)
        await model.confirmImport()
        XCTAssertEqual(model.alertObject?.isSuccessful, true)
        XCTAssertEqual(app.codes.accountData.map(\.name), ["Account"])
    }

    func testMergeAndOnboardingImport() async throws {
        let existing = Sample.totp(name: "old")
        let app = try await TestVault.unlockedApp(env: env, accounts: [existing])
        let extra = Sample.totp(name: "new")
        let file = try await BackupWriter.seal(accounts: [existing, extra], password: TestVault.password)
        let model = ImportViewModel(app: app)
        model.mergeIntoOpenVault = true
        model.enteredPassword = TestVault.password
        await model.importData(try JSONEncoder().encode(file))
        XCTAssertEqual(model.pendingPreview?.added.map(\.id), [extra.id])
        XCTAssertEqual(app.codes.codes.count, 1)
        await model.confirmImport()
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
        XCTAssertEqual(freshApp.phase, .onboarding)
        await onboarding.confirmImport()
        XCTAssertEqual(freshApp.phase, .unlocked)
        guard case .v2 = fresh.vault.state() else { return XCTFail("Missing restored vault") }
        XCTAssertTrue(fresh.preferences.get(key: .alreadyInited))
        XCTAssertTrue(fresh.preferences.get(key: .storageLocalKeychainEnable))
    }

    func testLegacyWrongAndFileHandler() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/legacy_codes.o2fa")
        let legacy = try Data(contentsOf: url)
        let model = ImportViewModel(app: AppModel(dependencies: env.dependencies))
        model.enteredPassword = "correct horse battery"
        await model.importData(legacy)
        await model.confirmImport()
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
        await waitUntil { importer.pendingPreview != nil }
        await importer.confirmImport()
        XCTAssertEqual(importer.alertObject?.isSuccessful, true)
    }

    func testConfirmedUpdatesUseStableIDAndRefuseAnOutdatedPreview() async throws {
        let local = Sample.hotp(counter: 31)
        let app = try await TestVault.unlockedApp(env: env, accounts: [local])
        var older = local
        older.name = "archived"
        older.counter = 2
        let editor = try XCTUnwrap(app.editor)
        let plan = try editor.previewImport([older])
        XCTAssertEqual(plan.plan.updates.count, 1)
        try editor.commitImport(plan)
        XCTAssertEqual(app.codes.accountData(id: local.id)?.name, local.name)
        try editor.commitImport(plan, confirmedUpdates: [local.id])
        let updated = try XCTUnwrap(app.codes.accountData(id: local.id))
        XCTAssertEqual(updated.name, "archived")
        XCTAssertEqual(updated.counter, 31)
        XCTAssertThrowsError(try editor.commitImport(plan, confirmedUpdates: [local.id]))
    }

    func testFailedFreshImportDoesNotCreateAnEmptyVault() async throws {
        let store = VaultStore(inMemory: true, defaults: env.defaults) { point in
            if point == .commitImport { throw CocoaError(.fileWriteOutOfSpace) }
        }.start()
        let vault = VaultService(keychain: env.keychain, storage: store, cloud: env.cloud,
                                 biometrics: env.biometrics, cloudEnabled: { false })
        do {
            _ = try await vault.createForImport(password: TestVault.password, saveKey: true, accounts: [Sample.totp(), Sample.hotp()])
            XCTFail()
        } catch { }
        XCTAssertNil(try store.vaultHeader())
        XCTAssertTrue(try store.accounts().isEmpty)
    }

    func testWeakHistoricalPasswordCanRestoreIntoVaultWithNewPassword() async throws {
        let app = AppModel(dependencies: env.dependencies)
        let model = ImportViewModel(app: app)
        let file = try await BackupWriter.seal(accounts: [Sample.hotp()], password: "old")
        model.enteredPassword = "old"
        await model.importData(try JSONEncoder().encode(file))
        XCTAssertNotNil(model.pendingPreview)
        XCTAssertFalse(model.canConfirm)
        XCTAssertNil(try env.storage.vaultHeader())
        model.newVaultPassword = TestVault.password
        model.newVaultConfirmation = TestVault.password
        await model.confirmImport()
        XCTAssertEqual(app.phase, .unlocked)
        app.lock()
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertEqual(app.codes.codes.count, 1)
    }

    func testFileOpenedBeforeUnlockIsKeptForTheImportSheet() async throws {
        _ = try await TestVault.realSession(vault: env.vault)
        let app = AppModel(dependencies: env.dependencies)
        let url = env.folder.appendingPathComponent("restore.o2fa")
        app.receiveBackup(url)
        XCTAssertEqual(app.pendingImportURL, url)
        XCTAssertFalse(app.canPresentBackup)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertTrue(app.canPresentBackup)
        app.noteScenePhase(.background)
        XCTAssertFalse(app.canPresentBackup)
        XCTAssertEqual(app.pendingImportURL, url)
    }

    func testFailedStoreReadReportsErrorWithoutOfferingAnEmptyBackup() async throws {
        var failReads = false
        let store = VaultStore(inMemory: true, defaults: env.defaults) { point in
            if failReads, point == .readAccounts { throw CocoaError(.fileReadNoPermission) }
        }.start()
        let vault = VaultService(keychain: env.keychain, storage: store, cloud: env.cloud,
                                 biometrics: env.biometrics, cloudEnabled: { false })
        let dependencies = Dependencies(vault: vault, storage: store, keychain: env.keychain,
                                        sync: SyncCoordinator(storage: store, cloud: env.cloud, syncingEnabled: false),
                                        clock: env.dependencies.clock, cloud: env.cloud, biometrics: env.biometrics,
                                        extensionFolder: env.folder)
        let app = AppModel(dependencies: dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        try app.editor?.add(name: "one", issuer: "", secret: Sample.secretBase32)

        failReads = true
        let exporter = ExportViewModel(app: app)
        exporter.passwordEntered = TestVault.password
        exporter.exportButtonAction()
        await waitUntil { exporter.exportResult != nil }
        XCTAssertEqual(exporter.exportResult?.isSuccessful, false)
        XCTAssertFalse(exporter.showExportView)
        XCTAssertNil(exporter.encryptedFile)
        XCTAssertNil(env.preferences.date(.lastBackup))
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

        let previous = Date(timeIntervalSince1970: 345)
        env.preferences.set(previous, for: .lastBackup)
        let exporter = ExportViewModel(app: app)
        exporter.passwordEntered = "wrong password!!"
        exporter.exportButtonAction()
        await waitUntil { exporter.exportResult != nil }
        XCTAssertFalse(exporter.isExporting)

        exporter.passwordEntered = TestVault.password
        exporter.exportButtonAction()
        await waitUntil { exporter.encryptedFile != nil }
        XCTAssertTrue(exporter.showExportView)
        XCTAssertEqual(env.preferences.date(.lastBackup), previous)
        exporter.exportHandler(.failure(URLError(.cancelled)))
        XCTAssertEqual(env.preferences.date(.lastBackup), previous)
        exporter.exportButtonAction()
        await waitUntil { exporter.encryptedFile != nil }
        exporter.exportHandler(.failure(CocoaError(.fileWriteNoPermission)))
        XCTAssertEqual(env.preferences.date(.lastBackup), previous)
        exporter.exportButtonAction()
        await waitUntil { exporter.encryptedFile != nil }
        exporter.exportHandler(.success(env.folder))
        XCTAssertEqual(exporter.passwordEntered, "")
        XCTAssertNotEqual(env.preferences.date(.lastBackup), previous)
    }
}
