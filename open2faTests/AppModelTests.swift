import XCTest
@testable import open2fa

@MainActor
final class AppModelTests: XCTestCase {
    func testPhasesUnlockAndLock() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let empty = AppModel(dependencies: env.dependencies)
        XCTAssertEqual(empty.phase, .onboarding)
        UserDefaultsService.set(true, forKey: .alreadyInited)
        XCTAssertEqual(AppModel(dependencies: env.dependencies).phase, .locked)
        UserDefaultsService.set(false, forKey: .alreadyInited)
        _ = try TestVault.fastSession(storage: env.storage)
        XCTAssertEqual(AppModel(dependencies: env.dependencies).phase, .locked)

        let app = AppModel(dependencies: env.dependencies)
        let session = try TestVault.fastSession(storage: env.storage)
        app.installPreviewSession(session)
        try app.editor?.add(name: "one", issuer: "GitHub", secret: Sample.secretBase32)
        await app.editor?.pendingReload?.value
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
        UserDefaultsService.set(60, for: .lockTimeout)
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
        UserDefaultsService.set(false, forKey: .storageLocalKeychainEnable)
        app.noteScenePhase(.active)
        await waitUntil { app.phase == .locked }

        UserDefaultsService.set(true, forKey: .storageLocalKeychainEnable)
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
        UserDefaultsService.set(true, for: .widgetNames)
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
