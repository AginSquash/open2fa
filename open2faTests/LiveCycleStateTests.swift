import SwiftUI
import XCTest
@testable import open2fa

final class LiveCycleStateTests: XCTestCase {
    func testNewClocksAgreeAcrossTheBoundaryRegardlessOfTheirStartTime() throws {
        let rollover = Date(timeIntervalSince1970: 1_800_000_000)
        for offset in [-0.95, -0.07, 0.0, 0.02, 0.83] {
            let time = rollover.addingTimeInterval(offset)
            for smooth in [false, true] {
                let timeline = CycleClockState.schedule(smooth: smooth)
                var ticks = timeline.entries(from: time, mode: .normal).makeIterator()
                let first = try XCTUnwrap(ticks.next())
                let second = try XCTUnwrap(ticks.next())
                XCTAssertEqual(CycleClockState.evaluate(at: first, period: 30).remainingSeconds, offset < 0 ? 1 : 30)
                XCTAssertEqual(second.timeIntervalSince(first), smooth ? 1.0 / 30 : 1, accuracy: 0.00001)
                if !smooth {
                    XCTAssertEqual(first.timeIntervalSince1970, floor(time.timeIntervalSince1970))
                }
            }
        }
    }

    func testCountdownTicksAtTheDeadlineEvenWhenShownMidSecond() throws {
        let boundary = Date(timeIntervalSince1970: 1_800_000_000)
        for offset in [0.0, 0.25, 0.83123, 0.99999] {
            let expiry = boundary.addingTimeInterval(offset)
            let timeline = CycleClockState.schedule(endingAt: expiry)
            let shown = expiry.addingTimeInterval(-29.6)
            var ticks = timeline.entries(from: shown, mode: .normal).makeIterator()
            for remaining in (0...30).reversed() {
                let tick = try XCTUnwrap(ticks.next())
                XCTAssertEqual(ceil(expiry.timeIntervalSince(tick)), Double(remaining))
                if offset == 0, remaining > 0 {
                    XCTAssertEqual(CycleClockState.evaluate(at: tick, period: 30).remainingSeconds, remaining)
                }
            }
        }
    }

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
