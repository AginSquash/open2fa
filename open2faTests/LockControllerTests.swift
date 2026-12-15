import UIKit
import XCTest
@testable import open2fa

@MainActor
final class LockControllerTests: XCTestCase {
    func testPhoneReturnsBeforeTimeout() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let probe = Probe()
        let lock = make(clock: clock, platform: .iPhone, probe: probe)
        lock.scenePhaseChanged(.inactive)
        clock.advance(10)
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.restores == 1 }
        XCTAssertEqual(probe.locks, 0)
        XCTAssertEqual(probe.wipes, 1)
    }

    func testPhoneTimeoutWithBiometrics() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let probe = Probe()
        var answer = true
        let lock = LockController(clock: clock, timeout: { 60 }, platform: .iPhone, biometricsEnabled: { true },
                                  reauthenticate: { probe.reauth += 1; return answer },
                                  onWipe: { probe.wipes += 1 }, onRestore: { probe.restores += 1 }, onLock: { probe.locks += 1 })
        lock.scenePhaseChanged(.inactive)
        clock.advance(61)
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.restores == 1 }
        XCTAssertEqual(probe.locks, 0)
        XCTAssertEqual(probe.reauth, 1)

        answer = false
        lock.scenePhaseChanged(.inactive)
        clock.advance(61)
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.locks == 1 }
        XCTAssertEqual(probe.reauth, 2)
    }

    func testPhoneTimeoutWithoutBiometricsDoesNotAsk() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let probe = Probe()
        let lock = make(clock: clock, platform: .iPhone, probe: probe)
        lock.scenePhaseChanged(.inactive)
        clock.advance(61)
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.locks == 1 }
        XCTAssertEqual(probe.reauth, 0)
        XCTAssertEqual(probe.restores, 0)
    }

    func testPhoneBackgroundWipes() {
        let probe = Probe()
        let lock = make(clock: ManualClock(), platform: .iPhone, probe: probe)
        lock.scenePhaseChanged(.background)
        XCTAssertEqual(probe.wipes, 1)
    }

    func testMacFocusDoesNotLock() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let probe = Probe()
        let lock = make(clock: clock, platform: .mac, probe: probe)
        clock.advance(3600)
        lock.tick()
        XCTAssertEqual(probe.locks, 0)
        XCTAssertEqual(probe.wipes, 0)
        lock.scenePhaseChanged(.inactive)
        clock.advance(10)
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.restores == 1 }
        XCTAssertEqual(probe.wipes, 0)
        XCTAssertEqual(probe.locks, 0)
    }

    func testCatalystWakeAfterTimeoutClosesVisibleSessionBeforeAuthentication() async throws {
        let clock = ManualClock(Date())
        let env = makeTestDependencies(clock: clock)
        defer { env.tearDown() }
        let app = try await TestVault.unlockedApp(env: env, accounts: [Sample.totp()])
        let editor = try XCTUnwrap(app.editor)
        let probe = Probe()
        let controller = LockController(clock: clock, timeout: { 60 }, platform: .mac, biometricsEnabled: { true },
                                        reauthenticate: { probe.reauth += 1; return true }, onWipe: { probe.wipes += 1 },
                                        onRestore: { probe.restores += 1 }, onLock: { app.lock(); probe.locks += 1 })
        controller.scenePhaseChanged(.inactive)
        XCTAssertFalse(app.codes.accountData.isEmpty)
        clock.advance(61) // No tick while the Mac sleeps.
        controller.scenePhaseChanged(.active)
        XCTAssertEqual(app.phase, .locked)
        XCTAssertTrue(app.codes.accountData.isEmpty)
        XCTAssertThrowsError(try editor.add(name: "revoked", issuer: "", secret: Sample.secretBase32))
        await Task.yield()
        XCTAssertEqual(probe.locks, 1)
        XCTAssertEqual(probe.reauth, 0)
        XCTAssertEqual(probe.restores, 0)
    }

    func testCatalystBackgroundOnlyRetainsTheUnexpiredPartOfGrace() throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let session = try TestVault.fastSession(storage: env.storage)
        let repository = AccountRepository(storage: env.storage)
        defer { repository.close() }
        let clock = ManualClock(Date())
        weak var owner: LockController?
        let controller = LockController(clock: clock, timeout: { 60 }, platform: .mac, biometricsEnabled: { false },
                                        reauthenticate: { false }, onWipe: {
            repository.suspendCrypto(retainFor: owner?.remainingGrace ?? 0)
        }, onRestore: { _ = repository.restoreAfterGrace() }, onLock: { repository.close() })
        owner = controller
        repository.resume(session)
        controller.scenePhaseChanged(.inactive)
        clock.advance(59)
        controller.scenePhaseChanged(.background)
        XCTAssertEqual(controller.remainingGrace, 1)
        controller.scenePhaseChanged(.active)
        XCTAssertNotNil(repository.activeSession)

        controller.scenePhaseChanged(.inactive)
        clock.advance(60)
        controller.scenePhaseChanged(.background)
        XCTAssertEqual(controller.remainingGrace, 0)
        XCTAssertNil(repository.activeSession)
        XCTAssertFalse(repository.restoreAfterGrace())
        controller.scenePhaseChanged(.active)
        XCTAssertFalse(repository.restoreAfterGrace())
    }

    func testDisconnectDropsWindowAndRevokesRetainedAppAndEditor() async throws {
        let env = makeTestDependencies()
        defer { env.tearDown() }
        let app = try await TestVault.unlockedApp(env: env, accounts: [Sample.totp()])
        let editor = try XCTUnwrap(app.editor)
        let window = UIWindow(frame: .zero)
        let delegate = SceneDelegate()
        delegate.window = window
        delegate.showApp(app, in: window)
        XCTAssertNotNil(env.dependencies.sync.openSession())
        delegate.disconnectWindow()
        XCTAssertNil(delegate.window)
        XCTAssertNil(window.rootViewController)
        XCTAssertNil(env.dependencies.sync.openSession())
        XCTAssertEqual(app.phase, .locked)
        XCTAssertTrue(app.codes.accountData.isEmpty)
        XCTAssertThrowsError(try editor.add(name: "revoked", issuer: "", secret: Sample.secretBase32))
        let epoch = app.presentationGeneration
        delegate.disconnectWindow()
        XCTAssertEqual(app.presentationGeneration, epoch)
    }

    func testZeroTimeoutLocks() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let probe = Probe()
        let lock = LockController(clock: clock, timeout: { 0 }, platform: .iPhone, biometricsEnabled: { false },
                                  reauthenticate: { false }, onWipe: { probe.wipes += 1 },
                                  onRestore: { probe.restores += 1 }, onLock: { probe.locks += 1 })
        lock.scenePhaseChanged(.inactive)
        clock.advance(1)
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.locks == 1 }
    }

    func testRepeatedLifecycleEventsUseTheFirstLossOfActivity() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let probe = Probe()
        let lock = make(clock: clock, platform: .iPhone, probe: probe)
        lock.scenePhaseChanged(.inactive)
        clock.advance(50)
        lock.scenePhaseChanged(.inactive)
        lock.scenePhaseChanged(.background)
        clock.advance(20)
        lock.scenePhaseChanged(.active)
        lock.scenePhaseChanged(.active)
        XCTAssertEqual(probe.locks, 1)
        XCTAssertEqual(probe.wipes, 1)
        XCTAssertEqual(probe.restores, 0)
    }

    func testBackgroundInvalidatesInFlightBiometricsAndDuplicateActiveDoesNotReprompt() async {
        let clock = ManualClock(Date())
        let probe = Probe()
        var pending: CheckedContinuation<Bool, Never>?
        let lock = LockController(clock: clock, timeout: { 0 }, platform: .iPhone, biometricsEnabled: { true },
                                  reauthenticate: {
                                      probe.reauth += 1
                                      return await withCheckedContinuation { pending = $0 }
                                  }, onWipe: { probe.wipes += 1 }, onRestore: { probe.restores += 1 }, onLock: { probe.locks += 1 })
        lock.scenePhaseChanged(.inactive)
        lock.scenePhaseChanged(.active)
        lock.scenePhaseChanged(.active)
        await waitUntil { pending != nil }
        XCTAssertEqual(probe.reauth, 1)
        lock.scenePhaseChanged(.background)
        pending?.resume(returning: true)
        pending = nil
        await Task.yield()
        XCTAssertEqual(probe.restores, 0)
        lock.scenePhaseChanged(.active)
        await waitUntil { pending != nil }
        pending?.resume(returning: true)
        await waitUntil { probe.restores == 1 }
        XCTAssertEqual(probe.reauth, 2)
    }

    func testBiometricPromptShowsLockScreenAndBackgroundShowsAppMark() async throws {
        guard LockPlatform.current == .iPhone,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("Requires an iOS window scene")
        }
        let env = makeTestDependencies()
        defer { env.tearDown() }
        _ = try await env.vault.unlock(password: TestVault.password, saveKey: true, enforcePolicy: true)
        let app = AppModel(dependencies: env.dependencies)
        let window = UIWindow(windowScene: scene)
        let delegate = SceneDelegate()
        delegate.window = window
        delegate.showApp(app, in: window)
        defer { delegate.disconnectWindow() }

        // Hold the mock biometric result until the scene becomes active again.
        app.noteScenePhase(.inactive)
        let login = LoginViewModel(app: app)
        login.tryBiometricAuth()
        login.tryBiometricAuth()
        await waitUntil { app.waitingForActivation }
        XCTAssertEqual(env.biometrics.calls, 1)
        XCTAssertEqual(app.biometricPrompt, .faceID)
        window.isHidden = false
        delegate.sceneWillResignActive(scene)
        window.layoutIfNeeded()
        let shield = try XCTUnwrap(window.subviews.last)
        XCTAssertTrue(shield.accessibilityViewIsModal)
        XCTAssertEqual(shield.frame, window.bounds)
        XCTAssertTrue(window.rootViewController?.view.accessibilityElementsHidden == true)
        XCTAssertEqual(shield.subviews.first?.frame, shield.bounds)
        XCTAssertFalse(app.codes.isActive)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
        attachment.name = "BiometricPrompt"
        attachment.lifetime = .keepAlways
        add(attachment)

        delegate.sceneDidEnterBackground(scene)
        XCTAssertNil(shield.superview)
        window.layoutIfNeeded()
        let backgroundShield = try XCTUnwrap(window.subviews.last)
        XCTAssertTrue(backgroundShield.accessibilityViewIsModal)
        XCTAssertEqual(backgroundShield.frame, window.bounds)
        let cover = try XCTUnwrap(backgroundShield.subviews.first)
        XCTAssertEqual(cover.accessibilityIdentifier, "privacy.appSwitcher")
        XCTAssertEqual(cover.frame, window.bounds)
        XCTAssertFalse(cover.isUserInteractionEnabled)
        XCTAssertTrue(window.rootViewController?.view.accessibilityElementsHidden == true)
        let preview = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let snapshot = XCTAttachment(data: preview, uniformTypeIdentifier: "public.png")
        snapshot.name = "AppSwitcher"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        await waitUntil { !login.isUnlocking }
        XCTAssertNil(app.biometricPrompt)
        XCTAssertFalse(app.codes.isActive)
    }

    func testShieldAccountsForCaptureAtConnectionActivationAndLossOfFocus() {
        for platform: LockPlatform in [.iPhone, .mac] {
            for phase: ScenePhaseShim in [.active, .inactive, .background] {
                XCTAssertTrue(SceneDelegate.needsPrivacyShield(phase: phase, captured: true, platform: platform))
            }
            XCTAssertFalse(SceneDelegate.needsPrivacyShield(phase: .active, captured: false, platform: platform))
            XCTAssertTrue(SceneDelegate.needsPrivacyShield(phase: .background, captured: false, platform: platform))
        }
        XCTAssertTrue(SceneDelegate.needsPrivacyShield(phase: .inactive, captured: false, platform: .iPhone))
        XCTAssertFalse(SceneDelegate.needsPrivacyShield(phase: .inactive, captured: false, platform: .mac))
    }

    func testWallClockMovedBackDoesNotExtendTheTimeout() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 100_000))
        let probe = Probe()
        let lock = make(clock: clock, platform: .iPhone, probe: probe)
        lock.scenePhaseChanged(.background)
        clock.advance(120)
        clock.setWallClock(Date(timeIntervalSince1970: 100_000 - 3600))
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.locks == 1 }
        XCTAssertEqual(probe.restores, 0)

        let mac = Probe()
        let macClock = ManualClock(Date(timeIntervalSince1970: 100_000))
        let macLock = make(clock: macClock, platform: .mac, probe: mac)
        macLock.scenePhaseChanged(.inactive)
        macClock.advance(61)
        macClock.setWallClock(Date(timeIntervalSince1970: 99_000))
        macLock.tick()
        XCTAssertEqual(mac.locks, 1)
    }

    func testWallClockMovedForwardDoesNotLock() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 100_000))
        let probe = Probe()
        let lock = make(clock: clock, platform: .iPhone, probe: probe)
        lock.scenePhaseChanged(.inactive)
        clock.advance(5)
        clock.setWallClock(Date(timeIntervalSince1970: 200_000))
        lock.scenePhaseChanged(.active)
        await waitUntil { probe.restores == 1 }
        XCTAssertEqual(probe.locks, 0)
    }

    func testSystemUptimeIsMonotonic() {
        let clock = SystemClock()
        let first = clock.uptime()
        XCTAssertGreaterThanOrEqual(clock.uptime(), first)
    }

    private func make(clock: ManualClock, platform: LockPlatform, probe: Probe) -> LockController {
        LockController(clock: clock, timeout: { 60 }, platform: platform, biometricsEnabled: { false },
                       reauthenticate: { probe.reauth += 1; return false },
                       onWipe: { probe.wipes += 1 }, onRestore: { probe.restores += 1 },
                       onLock: { probe.locks += 1 })
    }
}

private final class Probe {
    var wipes = 0
    var locks = 0
    var restores = 0
    var reauth = 0
}
