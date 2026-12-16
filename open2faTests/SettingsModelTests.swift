import XCTest
import LocalAuthentication
@testable import open2fa

@MainActor
final class SettingsModelTests: AppTestCase {
    func testBackupReminderTracksEnablingSync() async throws {
        let app = AppModel(dependencies: env.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        try await app.connectCloud(password: TestVault.password)
        XCTAssertTrue(env.preferences.get(key: .cloudSync))
        XCTAssertEqual(app.settings?.backupReminder, false)
        let settings = try XCTUnwrap(app.settings)
        settings.stopCloudSync()
        XCTAssertTrue(settings.backupReminder)
        settings.dismissBackupReminder()
        XCTAssertFalse(settings.backupReminder)
        settings.refreshBackupDeadline(now: Date().addingTimeInterval(15 * 86400))
        XCTAssertTrue(settings.backupReminder)
        settings.backupFileSaved()
        XCTAssertFalse(settings.backupReminder)
    }

    func testV1UpgradeKeepsSyncOrExplainsReconnection() async throws {
        let e = makeTestDependencies(cloudEnabled: true)
        defer { e.tearDown() }
        e.preferences.set(true, forKey: .cloudSync)
        _ = try TestVault.seedV1Vault(keychain: e.keychain, storage: e.storage, password: TestVault.password, accounts: [Sample.totp()])
        let app = AppModel(dependencies: e.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        await app.settings?.startupTask?.value
        await waitUntil { app.cloudConnectionMessage != nil }
        XCTAssertNotNil(e.cloud.header)
        XCTAssertFalse(e.preferences.get(key: .cloudSync))
        XCTAssertTrue(app.settings?.needsReconnect == true)
        app.lock()
        let next = AppModel(dependencies: e.dependencies)
        try await next.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false)
        XCTAssertTrue(next.settings?.needsReconnect == true)
        next.settings?.stopCloudSync()
        XCTAssertFalse(e.preferences.get(key: .cloudReconnect))
    }

    func testPasswordChangeRebindsAndDeliversNextEditWithoutRestart() async throws {
        let e = makeTestDependencies(cloudEnabled: true)
        defer { e.tearDown() }
        let app = AppModel(dependencies: e.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        try await app.connectCloud(password: TestVault.password)
        let sync = e.dependencies.sync
        let first = try XCTUnwrap(sync.verified)
        let settings = try XCTUnwrap(app.settings)
        try await settings.changePassword(current: TestVault.password, newPassword: "different test password")
        let current = try XCTUnwrap(sync.verified)
        XCTAssertNotEqual(first, current)
        XCTAssertEqual(current, try e.storage.cloudBinding())
        try app.editor?.add(name: "just added", issuer: "test", secret: Sample.secretBase32)
        XCTAssertEqual(sync.pendingCount, 1)
        let id = try XCTUnwrap(app.codes.codes.first?.id)
        let changes = OutgoingAccountChanges(storage: e.storage)
        XCTAssertThrowsError(try changes.prepare(ids: [id], binding: first))
        let wire = try XCTUnwrap(changes.prepare(ids: [id], binding: current).records.first)
        let other = VaultStore(inMemory: true)
        let session = try XCTUnwrap(sync.openSession())
        try other.persistCloudBinding(current, replacing: nil, with: session.header)
        try CloudInbox(storage: other).receive(modifications: [wire], deletions: [], scope: current.stateIdentifier, session: session)
        XCTAssertNotNil(try other.account(id: id))
        XCTAssertFalse(try changes.saved(wire))
        sync.accountDidChange()
        XCTAssertTrue(settings.backupReminder)
        XCTAssertTrue(settings.needsReconnect)
    }

    func testToggleOffCannotResumeInterruptedDeletion() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let settings = try await openSettings(env, session: session)
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        let job = CloudReplacement(id: UUID(), preview: preview, target: nil, binding: nil, manifest: [:])
        try env.storage.beginReplacement(job, verified: [])
        settings.onChangeCloudSync(false)
        XCTAssertFalse(settings.cloudBusy)
        XCTAssertNotNil(settings.pendingOperation)
        XCTAssertEqual(try env.storage.cloudReplacement(), job)
        XCTAssertNil(env.cloud.headMarker)
        XCTAssertEqual(env.cloud.deleteAccountsCount, 0)
    }

    func testOpenSettingsUsesUpdatedPasswordAndLockRevokesSecretGrant() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let app = AppModel(dependencies: env.dependencies)
        app.installPreviewSession(session)
        let account = Sample.totp()
        try app.importAccounts([account])
        let settings = try XCTUnwrap(app.settings)
        let oldGrant = try await settings.authorizeSecret(id: account.id, password: TestVault.password)
        XCTAssertThrowsError(try settings.revealSecret(id: "other", authorization: oldGrant))

        let newPassword = "another strong wrapping password"
        // The cloud/password coordinator accepted a newer wrapping after the settings screen opened.
        _ = try await env.vault.changePassword(current: TestVault.password, newPassword: newPassword, session: session)
        XCTAssertThrowsError(try settings.revealSecret(id: account.id, authorization: oldGrant))
        do {
            _ = try await settings.exportBackup(password: TestVault.password)
            XCTFail("backup authorized by superseded password")
        } catch TransferError.wrongPassword {}
        let exported = try await settings.exportBackup(password: newPassword)
        XCTAssertEqual(exported.count, 1)
        let grant = try await settings.authorizeSecret(id: account.id, password: newPassword)
        XCTAssertEqual(try settings.revealSecret(id: account.id, authorization: grant), account)
        app.lock()
        XCTAssertThrowsError(try settings.revealSecret(id: account.id, authorization: grant))
        do {
            _ = try await settings.exportBackup(password: newPassword)
            XCTFail("settings outlived their session")
        } catch AccountEditorError.locked {}
    }

    func testInitReadsFlagsAndCloud() async throws {
        env.preferences.set(true, forKey: .storageLocalKeychainEnable)
        env.preferences.set(true, for: .hideCodesUntilTap)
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
        XCTAssertNotNil(try env.keychain.getKey(context: LAContext()))
        try env.keychain.removeKey()
        env.keychain.failWrites = true
        settings.onChangeLocalKeychain(true)
        XCTAssertFalse(settings.isEnableLocalKeychain)
        XCTAssertTrue(settings.showKeychainText)
        settings.onChangeLocalKeychain(true)
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
        env.keychain.failWrites = false
        settings.onChangeLocalKeychain(true)
        settings.onChangeLocalKeychain(false)
        XCTAssertNil(try env.keychain.getKey(context: LAContext()))
    }

    func testKeychainRemovalFailureIsShownAndDoesNotDisableBiometrics() async throws {
        let settings = try await makeSettings()
        settings.onChangeLocalKeychain(true)
        env.keychain.failRemovals = true
        settings.onChangeLocalKeychain(false)
        XCTAssertTrue(settings.isEnableLocalKeychain)
        XCTAssertNotNil(settings.keychainError)
        XCTAssertTrue(env.preferences.get(key: .storageLocalKeychainEnable))
        XCTAssertNotNil(try env.keychain.getKey(context: LAContext()))
    }

    func testCloudToggleAndMerge() async throws {
        let local = try await TestVault.realSession(vault: env.vault)
        let settings = try await openSettings(env, session: local)
        settings.onChangeCloudSync(true)
        await waitUntil { !settings.cloudBusy }
        XCTAssertEqual(env.cloud.claimCount, 1)
        XCTAssertTrue(env.preferences.get(key: .cloudSync))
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
        XCTAssertTrue(env.preferences.get(key: .cloudSync))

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
        XCTAssertFalse(env.preferences.get(key: .cloudSync))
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
        XCTAssertTrue(env.preferences.get(key: .cloudSync))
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
        XCTAssertFalse(env.preferences.get(key: .cloudSync))
        XCTAssertNil(try env.storage.cloudBinding())
    }

    func testSyncStatusAndReminder() async throws {
        env.preferences.set(Date(timeIntervalSince1970: 10), for: .lastCloudSync)
        var settings = try await makeSettings()
        XCTAssertTrue(settings.syncStatusText.contains("10") || !settings.syncStatusText.isEmpty)
        env.cloud.accountStatus = .noAccount
        settings = try await makeSettings()
        XCTAssertFalse(settings.syncStatusText.isEmpty)

        env.preferences.set(true, forKey: .cloudSync)
        settings = try await makeSettings()
        XCTAssertTrue(settings.backupReminder, "A preference without a verified binding is not a backup")
        env.preferences.set(false, forKey: .cloudSync)
        env.preferences.set(Date().addingTimeInterval(3600), for: .backupReminderDismissedUntil)
        settings = try await makeSettings()
        XCTAssertFalse(settings.backupReminder)
        env.preferences.set(nil, for: .backupReminderDismissedUntil)
        env.preferences.set(true, forKey: .alreadyInited)
        settings = try await makeSettings()
        XCTAssertTrue(settings.backupReminder)
        env.preferences.set(Date().addingTimeInterval(-15 * 24 * 60 * 60), for: .lastBackup)
        settings = try await makeSettings()
        XCTAssertTrue(settings.backupReminder)
        env.preferences.set(Date().addingTimeInterval(-13 * 24 * 60 * 60), for: .lastBackup)
        settings = try await makeSettings()
        XCTAssertFalse(settings.backupReminder)
        settings.dismissBackupReminder()
        let until = try XCTUnwrap(env.preferences.date(.backupReminderDismissedUntil))
        XCTAssertEqual(until.timeIntervalSinceNow, 14 * 24 * 60 * 60, accuracy: 5)
    }

    func testFilesAndExport() async throws {
        let settings = try await makeSettings()
        settings.setHideCodes(true)
        XCTAssertTrue(env.preferences.bool(.hideCodesUntilTap))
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

        let exported = try await XCTUnwrap(app.settings).exportBackup(password: TestVault.password)
        let opened = try await BackupReader.accounts(from: exported.data, password: TestVault.password)
        XCTAssertEqual(opened.count, exported.count)
        XCTAssertNil(exportDeps.preferences.date(.lastBackup))
        XCTAssertNil(app.settings?.lastBackupDate)
        app.settings?.backupFileSaved()
        let saved = try XCTUnwrap(exportDeps.preferences.date(.lastBackup))
        XCTAssertEqual(app.settings?.lastBackupDate, saved)
        XCTAssertNil(env.preferences.date(.lastBackup))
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

@MainActor
final class CloudReplacementTests: AppTestCase {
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

    func testInterruptedBetweenMarkersRetainsJobButDoesNotDirtyRows() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let record = try encrypted(Sample.totp(), session: session)
        try env.storage.upsert([record])
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        let replacement = env.dependencies.sync.replacement
        env.cloud.afterHeadReservation = { throw URLError(.networkConnectionLost) }
        do { try await replacement.begin(preview: preview, session: session); XCTFail() } catch is URLError {}
        let job = try XCTUnwrap(env.storage.cloudReplacement())
        XCTAssertEqual(env.cloud.headMarker?.replacement, job.id)
        XCTAssertNil(env.cloud.fence.owner)
        XCTAssertEqual(try env.storage.account(id: record.id), record)
        let allowed = try await env.cloud.canAbandon(job)
        XCTAssertFalse(allowed)
        env.cloud.afterHeadReservation = nil
        try await replacement.resume(session: session)
        XCTAssertNil(try env.storage.cloudReplacement())
        XCTAssertEqual(env.cloud.replacementRows[record.id]?.accountData, record.accountData)
    }

    func testForeignReservationAndOfflineErrorsNeverDiscardJournal() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        let gate = TestGate()
        env.cloud.beforeReserve = { await gate.pause() }
        let service = env.dependencies.sync.replacement
        let attempt = Task { try await service.begin(preview: preview, session: session) }
        await gate.waitForArrival()
        env.cloud.header = session.header
        env.cloud.fence.owner = UUID()
        gate.release()
        do { try await attempt.value; XCTFail() } catch VaultUnlockError.headerConflict {}
        let job = try XCTUnwrap(env.storage.cloudReplacement())
        env.cloud.error = URLError(.notConnectedToInternet)
        do { try await service.resume(session: session); XCTFail() } catch is URLError {}
        XCTAssertEqual(try env.storage.cloudReplacement(), job)
        XCTAssertEqual(env.cloud.deleteAccountsCount, 0)
    }

    func testReplacedCloudRejectsPasswordChangeFromPreviousGenerationWithSameHeader() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let stale = try CloudBinding(accountID: env.cloud.accountID, dek: session.dek, header: session.header)
        try env.storage.persistCloudBinding(stale, replacing: session.header)
        env.cloud.header = session.header
        env.cloud.fence = CloudFenceState(generation: UUID(), vaultID: stale.vaultID, owner: nil)
        let writer = VaultService(keychain: env.keychain, storage: env.storage, cloud: env.cloud,
                                  biometrics: env.biometrics, cloudEnabled: { true })
        do {
            _ = try await writer.changePassword(current: TestVault.password, newPassword: "another strong password", session: session)
            XCTFail("The previous cloud generation requires reconnection")
        } catch VaultUnlockError.headerConflict {}
        XCTAssertEqual(env.cloud.header, session.header)
        XCTAssertEqual(try env.storage.vaultHeader(), session.header)
        XCTAssertNil(try env.storage.pendingPasswordChange())
    }

    func testLockBetweenReservationAndClearPreservesServerCopyUntilUnlock() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let old = try encrypted(Sample.totp(), session: session)
        env.cloud.replacementRows[old.id] = old
        env.cloud.hasAccounts = true
        let local = try encrypted(Sample.totp(name: "local"), session: session)
        try env.storage.upsert([local])
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        var active: VaultSession? = session
        env.cloud.replacementHook = { if $0 == .reserve { active = nil } }
        do {
            try await env.dependencies.sync.replacement.begin(preview: preview, session: active)
            XCTFail("Replacement needs the open session to verify its local copy")
        } catch AccountEditorError.locked {}
        XCTAssertEqual(try env.storage.cloudReplacement()?.phase, .clear)
        XCTAssertNotNil(env.cloud.replacementRows[old.id])
        env.cloud.replacementHook = nil
        try await env.dependencies.sync.replacement.resume(session: session)
        XCTAssertNil(env.cloud.replacementRows[old.id])
        XCTAssertNotNil(env.cloud.replacementRows[local.id])
    }

    func testInterruptedReserveResumesOnDisk() async throws { try await checkRestart(after: .reserve) }
    func testInterruptedClearResumesOnDisk() async throws { try await checkRestart(after: .clear) }
    func testLostUploadReplyResumesOnDisk() async throws { try await checkRestart(after: .upload) }
    func testLostPublishReplyResumesOnDisk() async throws { try await checkRestart(after: .publish) }

    private func checkRestart(after phase: CloudReplacement.Phase) async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let record = try encrypted(Sample.totp(), session: session)
        let disk = reopen()
        try disk.saveVaultHeader(session.header)
        try disk.upsert([record])
        XCTAssertFalse(try XCTUnwrap(disk.account(id: record.id)).needsSync)
        let old = try CloudBinding(accountID: env.cloud.accountID, dek: session.dek, header: session.header)
        env.cloud.header = session.header
        env.cloud.fence = CloudFenceState(generation: nil, vaultID: old.vaultID, owner: nil)
        let oldRecord = try await env.cloud.syncFence(for: old)
        let current = try await CloudVaultPreview.read(from: env.cloud)
        let sync = SyncCoordinator(storage: disk, cloud: env.cloud, syncingEnabled: false)
        env.cloud.replacementHook = { step in if step == phase { throw URLError(.networkConnectionLost) } }
        do {
            try await sync.replacement.begin(preview: current, session: session)
            XCTFail("Expected the injected interruption")
        } catch let error as URLError { XCTAssertEqual(error.code, .networkConnectionLost) }
        XCTAssertEqual(try disk.cloudReplacement()?.phase, phase)
        XCTAssertNotNil(try disk.account(id: record.id))
        XCTAssertNil(try disk.cloudBinding())

        env.cloud.replacementHook = nil
        let restarted = reopen()
        let nextSync = SyncCoordinator(storage: restarted, cloud: env.cloud, syncingEnabled: false)
        try await nextSync.replacement.resume(session: session)
        XCTAssertNil(try restarted.cloudReplacement())
        XCTAssertFalse(try XCTUnwrap(restarted.account(id: record.id)).needsSync)
        XCTAssertEqual(env.cloud.replacementRows[record.id]?.accountData, record.accountData)
        let binding = try XCTUnwrap(restarted.cloudBinding())
        XCTAssertNotEqual(binding.stateIdentifier, old.stateIdentifier)
        XCTAssertEqual(binding.generation, env.cloud.fence.generation)
        XCTAssertNotEqual(try CloudFenceState.decode(oldRecord).generation, env.cloud.fence.generation)
        do {
            _ = try await env.cloud.syncFence(for: old)
            XCTFail("An old engine cannot get the fence for this generation")
        } catch VaultUnlockError.headerConflict {}
        _ = try await env.cloud.syncFence(for: binding)
    }

    func testConcurrentEditIsDeliveredEvenAfterFinalHeaderWasPublished() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let disk = reopen()
        try disk.saveVaultHeader(session.header)
        var account = Sample.totp(name: "original")
        let first = try encrypted(account, session: session)
        try disk.upsert([first])
        account.name = "renamed"
        let newest = try encrypted(account, session: session)
        let sync = SyncCoordinator(storage: disk, cloud: env.cloud, syncingEnabled: false)
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        var applied = false
        env.cloud.replacementHook = { step in
            if step == .publish, !applied {
                applied = true
                try disk.saveLocalChanges([newest])
            }
        }
        try await sync.replacement.begin(preview: preview, session: session)
        XCTAssertTrue(applied)
        XCTAssertEqual(env.cloud.replacementRows[account.id]?.accountData, newest.accountData)
        XCTAssertFalse(try XCTUnwrap(disk.account(id: account.id)).needsSync)
        XCTAssertNil(try disk.cloudReplacement())
    }

    func testUnreadableLocalCopyCannotStartReplacement() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        let disk = reopen()
        try disk.saveVaultHeader(session.header)
        var damaged = try encrypted(Sample.totp(), session: session)
        damaged.accountData[damaged.accountData.startIndex] ^= 1
        try disk.upsert([damaged])
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        let sync = SyncCoordinator(storage: disk, cloud: env.cloud, syncingEnabled: false)
        do {
            try await sync.replacement.begin(preview: preview, session: session)
            XCTFail("Expected incompleteVault")
        } catch VaultUnlockError.incompleteVault {}
        XCTAssertNil(try disk.cloudReplacement())
        XCTAssertNil(env.cloud.headMarker)
        XCTAssertNil(env.cloud.fence.owner)
        XCTAssertEqual(env.cloud.deleteAccountsCount, 0)
    }

    func testOnboardingCleanupRestartsWithoutLocalHeader() async throws {
        let session = try await TestVault.realSession(vault: env.vault)
        env.cloud.header = session.header
        let record = try encrypted(Sample.totp(), session: session)
        env.cloud.replacementRows[record.id] = record
        env.cloud.hasAccounts = true
        let preview = try await CloudVaultPreview.read(from: env.cloud)
        let disk = reopen()
        let sync = SyncCoordinator(storage: disk, cloud: env.cloud, syncingEnabled: false)
        env.cloud.replacementHook = { step in if step == .clear { throw URLError(.networkConnectionLost) } }
        do {
            try await sync.replacement.begin(preview: preview, session: nil)
            XCTFail("Expected the injected interruption")
        } catch is URLError {}
        XCTAssertNotNil(try disk.cloudReplacement())
        env.cloud.replacementHook = nil
        let reopened = reopen()
        let next = SyncCoordinator(storage: reopened, cloud: env.cloud, syncingEnabled: false)
        try await next.replacement.resume(session: nil)
        XCTAssertNil(try reopened.cloudReplacement())
        XCTAssertTrue(env.cloud.replacementRows.isEmpty)
        let header = try await env.cloud.fetchVaultHeader()
        XCTAssertNil(header)
        XCTAssertNil(try reopened.vaultHeader())
        XCTAssertFalse(env.preferences.get(key: .cloudSync))
    }

    private func reopen() -> VaultStore {
        VaultStore(inMemory: false, url: env.folder.appendingPathComponent("replacement.store"),
                   legacyRealmURL: env.folder.appendingPathComponent("absent.realm"), defaults: env.defaults).start()
    }

    private func encrypted(_ account: AccountData, session: VaultSession) throws -> AccountRecord {
        let crypto = CryptoService(key: session.dek)
        defer { crypto.wipe() }
        let blob = try VaultService.reencrypted(account, crypto: crypto)
        return AccountRecord(id: blob.id, iv: blob.iv, accountData: blob.accountData,
                             cipherVersion: blob.cipherVersion, isDeleted: false)
    }
}
