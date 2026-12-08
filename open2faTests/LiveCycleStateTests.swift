import XCTest
@testable import open2fa

final class LiveCycleStateTests: XCTestCase {
    func testThirtySecondStepBoundariesAndExpiringThreshold() {
        let start = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 0.0), period: 30)
        XCTAssertEqual(start.remainingSeconds, 30)
        XCTAssertEqual(start.progress, 1.0, accuracy: 0.0001)
        XCTAssertFalse(start.isExpiring)

        let justBeforeExpiring = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 24.99), period: 30)
        XCTAssertEqual(justBeforeExpiring.remainingSeconds, 6)
        XCTAssertEqual(justBeforeExpiring.progress, 5.01 / 30.0, accuracy: 0.001)
        XCTAssertFalse(justBeforeExpiring.isExpiring)

        let exactExpiringBoundary = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 25.0), period: 30)
        XCTAssertEqual(exactExpiringBoundary.remainingSeconds, 5)
        XCTAssertEqual(exactExpiringBoundary.progress, 5.0 / 30.0, accuracy: 0.0001)
        XCTAssertTrue(exactExpiringBoundary.isExpiring)

        let almostZero = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 29.99), period: 30)
        XCTAssertEqual(almostZero.remainingSeconds, 1)
        XCTAssertEqual(almostZero.progress, 0.01 / 30.0, accuracy: 0.001)
        XCTAssertTrue(almostZero.isExpiring)

        let nextStepStart = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 30.0), period: 30)
        XCTAssertEqual(nextStepStart.remainingSeconds, 30)
        XCTAssertEqual(nextStepStart.progress, 1.0, accuracy: 0.0001)
        XCTAssertFalse(nextStepStart.isExpiring)
    }

    func testCustomSixtySecondPeriod() {
        let mid = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 30.0), period: 60)
        XCTAssertEqual(mid.remainingSeconds, 30)
        XCTAssertEqual(mid.progress, 0.5, accuracy: 0.0001)
        XCTAssertFalse(mid.isExpiring)

        let expiring = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 55.5), period: 60)
        XCTAssertEqual(expiring.remainingSeconds, 5)
        XCTAssertTrue(expiring.isExpiring)
    }

    func testInvalidTimestampsAndPeriodsFailSafely() {
        let negative = CycleClockState.evaluate(at: Date(timeIntervalSince1970: -5.0), period: 30)
        XCTAssertEqual(negative, CycleClockState(remainingSeconds: 0, progress: 0, isExpiring: false))

        let zeroPeriod = CycleClockState.evaluate(at: Date(timeIntervalSince1970: 10.0), period: 0)
        XCTAssertEqual(zeroPeriod, CycleClockState(remainingSeconds: 0, progress: 0, isExpiring: false))

        let infinite = CycleClockState.evaluate(at: Date(timeIntervalSince1970: .infinity), period: 30)
        XCTAssertEqual(infinite, CycleClockState(remainingSeconds: 0, progress: 0, isExpiring: false))
    }
}
