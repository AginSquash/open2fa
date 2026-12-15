import CloudKit
import LocalAuthentication
import XCTest
@testable import open2fa

@MainActor
final class ReviewTests: AppTestCase {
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

    func testHigherCounterFromGoogleMustNotBeSilentlySkipped() async throws {
        let account = Sample.hotp(counter: 1)
        let app = try await TestVault.unlockedApp(env: env, accounts: [account])
        let input = MigrationPayloadFixture.otp(secret: account.secret, name: account.name, issuer: account.issuer,
                                                algorithm: 1, digits: 1, type: 1, counter: 25)
        let editor = try XCTUnwrap(app.editor)
        let result = editor.importFromGAuth(gauthString: MigrationPayloadFixture.url(accounts: [input]))
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(app.codes.accountData.first?.counter, 25, result.summary)
    }

    func testDisputedEditMustNotBeOfferedForUpload() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let binding = try CloudBinding(accountID: env.cloud.accountID, dek: session.dek, header: session.header)
        try env.storage.persistCloudBinding(binding, replacing: session.header)
        let repository = AccountRepository(storage: env.storage)
        repository.bind(session) {}
        let local = Sample.totp()
        try repository.add(local)
        var remote = local
        remote.secret = Sample.rfcSecret
        remote.modified_date.addTimeInterval(10)
        let update = try VaultService.reencrypted(remote, crypto: CryptoService(key: session.dek))
        let wire = AccountCloudRecord.makeRecord(AccountRecord(id: remote.id, iv: update.iv, accountData: update.accountData,
                                        cipherVersion: 2, isDeleted: false, modifiedAt: remote.modified_date))
        let inbox = env.dependencies.sync.inbox
        let scope = binding.stateIdentifier
        try inbox.receive(modifications: [wire], deletions: [], scope: scope, session: session)
        XCTAssertEqual(try inbox.heldPackets(scope: scope).map(\.reason), ["pendingEdit"])
        let deferred = try inbox.awaitingDecryption(scope: scope)
        let outgoing = OutgoingAccountChanges(storage: env.storage)
        let offered = deferred.contains(local.id) ? nil : try outgoing.record(for: local.id)
        XCTAssertTrue(offered == nil, "Disputed row is eligible for upload")
    }

    func testNewerHOTPInStoreMustNotRewindOnPin() async throws {
        let account = Sample.hotp(counter: 1)
        let app = try await TestVault.unlockedApp(env: env, accounts: [account])
        let other = AccountRepository(storage: env.storage)
        let header = try XCTUnwrap(env.storage.vaultHeader())
        other.bind(VaultSession(dek: Data(repeating: 0x11, count: 32), legacyKey: nil, header: header)) {}
        var advanced = account
        advanced.counter = 25
        try other.update(advanced)
        XCTAssertEqual(try other.account(id: account.id)?.counter, 25)
        try app.editor?.setFavorite(id: account.id, true)
        XCTAssertEqual(try other.account(id: account.id)?.counter, 25)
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
        if let header = try env.storage.vaultHeader() {
            let key = try await CryptoService.deriveKey(password: TestVault.password, salt: header.salt, iterations: header.iterations)
            XCTAssertTrue(header.unwrapDEK(kek: key) != nil, "Backup password no longer opens the restored vault")
        }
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
        login.loginButtonAction()
        await Task.yield()
        app.noteScenePhase(.inactive)
        app.noteScenePhase(.background)
        await waitUntil { !login.isUnlocking }
        (env.dependencies.clock as? ManualClock)?.advance(600)
        app.noteScenePhase(.active)
        XCTAssertFalse(app.codes.isActive)
        XCTAssertNotEqual(app.phase, .unlocked)
    }

    func testObsoleteBiometricFlagMustBeRepaired() async throws {
        _ = try await TestVault.realSession(vault: env.vault)
        env.preferences.set(true, forKey: .biometricKeyStored)
        env.preferences.set(true, forKey: .storageLocalKeychainEnable)
        do { _ = try await env.vault.unlockWithBiometrics(); XCTFail() } catch VaultUnlockError.keyNotSaved {}
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: false)
        XCTAssertNotNil(try env.keychain.getKey(context: LAContext()))
    }

    func testLastTagRemovalMustNotHideEverything() async throws {
        var tagged = Sample.totp()
        tagged.tags = ["Work"]
        let app = try await TestVault.unlockedApp(env: env, accounts: [tagged, Sample.totp(name:"second")])
        app.codes.selectedTag = "Work"
        try app.editor?.delete(id: tagged.id)
        XCTAssertTrue(app.codes.availableTags.isEmpty)
        XCTAssertEqual(app.codes.visible().count, 1)
    }

    func testBackupReminderTracksEnablingSync() async throws {
        let app = AppModel(dependencies: env.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        try await app.connectCloud(password: TestVault.password)
        XCTAssertTrue(env.preferences.get(key: .cloudSync))
        XCTAssertEqual(app.settings?.backupReminder, false)
    }

    func testOfflineIsNotEmptyCloud() async throws {
        env.cloud.error = URLError(.notConnectedToInternet)
        let app = AppModel(dependencies: env.dependencies)
        let vm = LoginViewModel(app: app)
        let found = await vm.checkCloudForManualRestore()
        XCTAssertTrue(found || vm.errorDiscription != nil, "Offline has no separate error")
    }

    func testV1UpgradeKeepsSyncOrExplainsReconnection() async throws {
        let e = makeTestDependencies(cloudEnabled: true)
        defer { e.tearDown() }
        e.preferences.set(true, forKey: .cloudSync)
        _ = try TestVault.seedV1Vault(keychain: e.keychain, storage: e.storage, password: TestVault.password, accounts: [Sample.totp()])
        let app = AppModel(dependencies: e.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        await app.settings?.startupTask?.value
        for _ in 0..<10 { await Task.yield() }
        XCTAssertNotNil(e.cloud.header)
        XCTAssertTrue(e.preferences.get(key: .cloudSync) || app.cloudConnectionMessage != nil)
    }

    func testDamagedForeignRowsAreReported() async throws {
        let app = try await TestVault.unlockedApp(env: env)
        let data = Data(#"{"services":[{"name":"One","secret":"MY======","otp":{"tokenType":"TOTP"}},{"name":"Two","secret":"MY======"}]}"#.utf8)
        let importer = try app.importService(merge: true)
        let preview = try importer.prepare(plaintext: data)
        XCTAssertEqual(preview.preview.added.count + preview.invalidRows + preview.preview.skipped, 2)
    }
}

extension ReviewTests {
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
    }

    func testChangedHeaderBeforeReservationAllowsLocalRecovery() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        // State at the end of beginReplacement, before the first network call to reserve.
        let id = UUID()
        let binding = try CloudBinding(accountID: preview.account, dek: session.dek, header: session.header, generation: id)
        let job = CloudReplacement(id: id, preview: preview, target: session.header, binding: binding, manifest: [:])
        try env.storage.beginReplacement(job, verified: [])
        env.cloud.header = session.header
        for _ in 0..<2 {
            do {
                try await env.dependencies.sync.replacement.resume(session: session)
            } catch VaultUnlockError.headerConflict {}
        }
        XCTAssertNil(env.cloud.headMarker)
        XCTAssertNil(env.cloud.fence.owner)
        XCTAssertEqual(env.cloud.deleteAccountsCount, 0)
        do {
            _ = try await env.vault.changePassword(current: TestVault.password, newPassword: "different test password", session: session)
        } catch VaultUnlockError.headerConflict {
            XCTFail("Unreserved journal still blocks the local password change")
        }
    }
}
