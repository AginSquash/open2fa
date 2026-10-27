import XCTest
@testable import open2fa

@MainActor
final class LockControllerTests: XCTestCase {
    func testPhoneResignWipesAndTimeoutLocks() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 1_000))
        let probe = Probe()
        let lock = make(clock: clock, platform: .iPhone, probe: probe)
        lock.scenePhaseChanged(.inactive)
        XCTAssertEqual(probe.wipes, 1)
        XCTAssertEqual(probe.locks, 0)
        clock.advance(61)
        lock.scenePhaseChanged(.active)
        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(probe.locks, 1)
    }

    func testMacFocusDoesNotWipe() {
        let clock = ManualClock()
        let probe = Probe()
        let lock = make(clock: clock, platform: .mac, probe: probe)
        lock.scenePhaseChanged(.inactive)
        XCTAssertEqual(probe.wipes, 0)
        lock.tick()
        XCTAssertEqual(probe.locks, 0)
        clock.advance(61)
        lock.tick()
        XCTAssertEqual(probe.locks, 1)
    }

    func testMacBackgroundWipes() {
        let probe = Probe()
        let lock = make(clock: ManualClock(), platform: .mac, probe: probe)
        lock.scenePhaseChanged(.background)
        XCTAssertEqual(probe.wipes, 1)
    }

    private func make(clock: ManualClock, platform: LockPlatform, probe: Probe) -> LockController {
        LockController(clock: clock, timeout: { 60 }, platform: platform, biometricsEnabled: { false },
                       reauthenticate: { false }, onWipe: { probe.wipes += 1 }, onRestore: { probe.restores += 1 },
                       onLock: { probe.locks += 1 })
    }
}

private final class Probe {
    var wipes = 0
    var locks = 0
    var restores = 0
}
