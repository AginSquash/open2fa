import XCTest
@testable import open2fa

@MainActor
final class AppModelTests: XCTestCase {
    func testOpeningAFileWaitsForTheFirstAccountSnapshot() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        _ = try await TestVault.realSession(vault: env.vault)
        let gate = TestGate()
        env.dependencies.afterAccountDecryption = { await gate.pause() }
        let app = AppModel(dependencies: env.dependencies)
        let file = env.folder.appendingPathComponent("restore.o2fa")
        app.receiveBackup(file)
        let opening = Task { try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false) }
        await gate.waitForArrival()
        XCTAssertFalse(app.isVaultReady)
        XCTAssertFalse(app.canPresentBackup)
        XCTAssertEqual(app.pendingImportURL, file)
        gate.release()
        try await opening.value
        XCTAssertTrue(app.isVaultReady)
        XCTAssertTrue(app.codes.codes.isEmpty)
        XCTAssertTrue(app.canPresentBackup)
        app.lock()
        XCTAssertFalse(app.isVaultReady)
    }

    func testLockDuringDecryptionCannotPublishAnOutdatedSnapshot() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let app = AppModel(dependencies: env.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        try app.importAccounts([Sample.totp()])
        app.lock()
        let gate = TestGate()
        env.dependencies.afterAccountDecryption = { await gate.pause() }
        let opening = Task { try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: false) }
        await gate.waitForArrival()
        app.lock()
        gate.release()
        do {
            try await opening.value
            XCTFail("Opening should have been invalidated by the lock")
        } catch AccountEditorError.locked {}
        XCTAssertEqual(app.phase, .locked)
        XCTAssertFalse(app.isVaultReady)
        XCTAssertFalse(app.codes.hasLoadedSnapshot)
        XCTAssertTrue(app.codes.codes.isEmpty)
    }

    func testReturnWithinGraceShowsLocalAccountsBeforeCloudVerificationCompletes() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        env.preferences.set(60, for: .lockTimeout)
        let app = AppModel(dependencies: env.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: false, enforcePolicy: true)
        let account = Sample.totp()
        try app.importAccounts([account])
        try await app.connectCloud(password: TestVault.password)
        app.noteScenePhase(.background)
        XCTAssertFalse(app.isVaultReady)
        let gate = TestGate()
        env.cloud.beforeHeaderRead = { await gate.pause() }
        app.noteScenePhase(.active)
        await gate.waitForArrival()
        XCTAssertTrue(app.isVaultReady)
        XCTAssertEqual(app.codes.codes.map(\.id), [account.id])
        gate.release()
        app.lock()
    }

    func testRevealWaitsForForegroundAndBackgroundInvalidatesPrompt() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let app = AppModel(dependencies: env.dependencies)
        try await app.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let account = Sample.totp()
        try app.importAccounts([account])
        let generation = app.presentationGeneration
        let settings = try XCTUnwrap(app.settings)
        env.biometrics.onPrompt = { [weak app] in app?.noteScenePhase(.inactive) }
        let approval = Task { try await app.authorizeSecretWithBiometrics(id: account.id) }
        await waitUntil { app.waitingForActivation }
        XCTAssertEqual(app.presentationGeneration, generation)
        app.noteScenePhase(.active)
        let token = try await approval.value
        XCTAssertEqual(try settings.revealSecret(id: account.id, authorization: token).id, account.id)
        XCTAssertThrowsError(try settings.revealSecret(id: "another", authorization: token))

        let interrupted = Task { try await app.authorizeSecretWithBiometrics(id: account.id) }
        await waitUntil { app.waitingForActivation }
        app.noteScenePhase(.background)
        do { _ = try await interrupted.value; XCTFail("Accepted an interrupted prompt") }
        catch AccountEditorError.locked {}
        XCTAssertTrue(app.codes.codes.isEmpty)
        XCTAssertNotEqual(app.presentationGeneration, generation)
        XCTAssertThrowsError(try settings.revealSecret(id: account.id, authorization: token))
    }

    func testInactiveAttemptWaitsForActivationAndSupersededAttemptCannotOpen() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let app = AppModel(dependencies: env.dependencies)
        let first = app.beginUnlock()
        let session = try TestVault.fastSession(storage: env.storage)
        app.noteScenePhase(.inactive)
        let pending = Task { try await app.finishUnlock(session, attempt: first) }
        await waitUntil { app.waitingForActivation }
        XCTAssertFalse(app.codes.isActive)
        let next = app.beginUnlock()
        do { try await pending.value; XCTFail() } catch AccountEditorError.locked {}
        XCTAssertEqual(app.phase, .locked)
        let resumed = Task { try await app.finishUnlock(session, attempt: next) }
        await waitUntil { app.waitingForActivation }
        XCTAssertFalse(app.codes.isActive)
        app.noteScenePhase(.active)
        try await resumed.value
        XCTAssertTrue(app.codes.isActive)
        do { try await app.finishUnlock(session, attempt: first); XCTFail() } catch AccountEditorError.locked {}
        XCTAssertTrue(app.codes.isActive)
    }

    func testCommittedCreationStaysClosedIfBackgroundWins() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let app = AppModel(dependencies: env.dependencies)
        let attempt = app.beginUnlock()
        app.noteScenePhase(.background)
        let session = try TestVault.fastSession(storage: env.storage)
        do { try await app.finishUnlock(session, attempt: attempt); XCTFail() } catch AccountEditorError.locked {}
        app.noteScenePhase(.active)
        XCTAssertEqual(app.phase, .locked)
        XCTAssertFalse(app.codes.isActive)
        XCTAssertNil(app.settings)
        XCTAssertNil(app.editor)
    }

    func testPhasesUnlockAndLock() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let empty = AppModel(dependencies: env.dependencies)
        XCTAssertEqual(empty.phase, .onboarding)
        env.preferences.set(true, forKey: .alreadyInited)
        XCTAssertEqual(AppModel(dependencies: env.dependencies).phase, .locked)
        env.preferences.set(false, forKey: .alreadyInited)
        _ = try TestVault.fastSession(storage: env.storage)
        XCTAssertEqual(AppModel(dependencies: env.dependencies).phase, .locked)

        let app = AppModel(dependencies: env.dependencies)
        let session = try TestVault.fastSession(storage: env.storage)
        app.installPreviewSession(session)
        try app.editor?.add(name: "one", issuer: "GitHub", secret: Sample.secretBase32)

        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertFalse(app.codes.codes.isEmpty)
        XCTAssertTrue(app.codes.isActive)
        app.lock()
        XCTAssertEqual(app.phase, .locked)
        XCTAssertTrue(app.codes.codes.isEmpty)
        XCTAssertNil(app.editor)
        XCTAssertNil(app.settings)
    }

    func testBiometricSceneAndImport() async throws {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let env = makeTestDependencies(clock: clock)
        defer { env.tearDown() }
        env.preferences.set(60, for: .lockTimeout)
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let app = AppModel(dependencies: env.dependencies)
        try await app.unlockWithBiometrics()
        XCTAssertEqual(app.phase, .unlocked)

        app.noteScenePhase(.inactive)
        await waitUntil { app.codes.codes.isEmpty }
        app.noteScenePhase(.active)
        await waitUntil { app.codes.isActive }

        app.noteScenePhase(.background)
        clock.advance(61)
        env.preferences.set(false, forKey: .storageLocalKeychainEnable)
        app.noteScenePhase(.active)
        await waitUntil { app.phase == .locked }

        env.preferences.set(true, forKey: .storageLocalKeychainEnable)
        try await app.unlockWithBiometrics()
        app.noteScenePhase(.background)
        clock.advance(61)
        app.noteScenePhase(.active)
        await waitUntil(timeout: 2) { app.phase == .unlocked && app.codes.isActive }

        app.lock()
        XCTAssertThrowsError(try app.importAccounts([Sample.totp()])) { if case AccountEditorError.locked = $0 {} else { XCTFail() } }
        XCTAssertEqual(app.phase, .locked)
    }

    func testNoMetadataIsPublishedWhileTimerAndRemoteHeaderUpdate() async throws {
        let clock = ManualClock(Date(timeIntervalSince1970: 59))
        let env = makeTestDependencies(clock: clock, cloudEnabled: true)
        defer { env.tearDown() }
        env.preferences.set(true, for: .widgetNames)
        let app = try await TestVault.unlockedApp(env: env, accounts: [Sample.totp(name: "one")])
        let widget = env.folder.appendingPathComponent("widget.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: widget.path))

        let before = app.codes.codes.first?.currentCode
        clock.advance(30)
        await waitUntil(timeout: 1) { app.codes.codes.first?.currentCode != before }

        let header = try XCTUnwrap(env.storage.vaultHeader())
        var newer = header
        newer.revision += 1
        newer.authenticate(dek: Data(repeating: 0x11, count: 32))
        env.cloud.header = newer
        let reopened = AppModel(dependencies: env.dependencies)
        reopened.installPreviewSession(VaultSession(dek: Data(repeating: 0x11, count: 32), legacyKey: nil, header: header))
        try await reopened.connectCloud(password: nil)
        XCTAssertEqual(try env.storage.vaultHeader()?.revision, newer.revision)
        XCTAssertNotNil(try env.storage.cloudBinding())
    }
}
