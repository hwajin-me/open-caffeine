@testable import OpenCaffeine
import XCTest

@MainActor
final class PanelClockTests: XCTestCase {
    private final class FakeDate {
        var value = Date(timeIntervalSince1970: 1000)
        func advance(by seconds: TimeInterval) { value = value.addingTimeInterval(seconds) }
    }

    private let date = FakeDate()

    private func makeClock(interval: TimeInterval = 60) -> PanelClock {
        PanelClock(interval: interval) { [date] in date.value }
    }

    private func spinRunLoop(for seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testDefaultsToTheSystemClock() {
        let before = Date()
        let clock = PanelClock()
        XCTAssertGreaterThanOrEqual(clock.now, before)
        XCTAssertLessThanOrEqual(clock.now, Date())
        XCTAssertFalse(clock.isRunning)
    }

    func testIsStoppedUntilStarted() {
        let clock = makeClock()
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(clock.now, date.value)
    }

    func testStartRefreshesNowImmediately() {
        let clock = makeClock()
        date.advance(by: 3600)  // the panel was hidden for an hour
        clock.start()
        defer { clock.stop() }
        XCTAssertTrue(clock.isRunning)
        XCTAssertEqual(clock.now, date.value)
    }

    func testTimerLeavesMacOSRoomToGroupWakeUps() throws {
        let clock = makeClock(interval: 1)
        clock.start()
        defer { clock.stop() }
        XCTAssertEqual(try XCTUnwrap(clock.timer).tolerance, 0.1, accuracy: 0.001)
    }

    func testReleasingClockInvalidatesItsRunLoopTimer() throws {
        var clock: PanelClock? = makeClock()
        let released = { [weak clock] in clock == nil }
        clock?.start()
        let timer = try XCTUnwrap(clock?.timer)
        clock = nil
        XCTAssertTrue(released())
        XCTAssertFalse(timer.isValid)
    }

    func testTickRefreshesNow() {
        let clock = makeClock()
        date.advance(by: 1)
        clock.tick()
        XCTAssertEqual(clock.now, date.value)
    }

    func testTicksWhileRunningAndNotAfterStop() {
        let clock = makeClock(interval: 0.02)
        clock.start()
        date.advance(by: 1)
        spinRunLoop(for: 0.2)
        XCTAssertEqual(clock.now, date.value, "should tick while the panel is open")

        clock.stop()
        XCTAssertFalse(clock.isRunning)
        let frozen = clock.now
        date.advance(by: 1)
        spinRunLoop(for: 0.2)
        XCTAssertEqual(clock.now, frozen, "must not tick while the panel is hidden")
    }

    func testStartingTwiceLeavesNoTimerRunningAfterStop() {
        let clock = makeClock(interval: 0.02)
        clock.start()
        clock.start()
        clock.stop()
        let frozen = clock.now
        date.advance(by: 1)
        spinRunLoop(for: 0.2)
        XCTAssertEqual(clock.now, frozen)
    }

    func testRestsWhileNothingCountsDown() {
        let clock = makeClock()
        clock.hasCountdown = false
        clock.start()
        XCTAssertFalse(clock.isRunning)

        date.advance(by: 90)
        clock.hasCountdown = true  // a timed session starts while the panel is open
        XCTAssertTrue(clock.isRunning)
        XCTAssertEqual(clock.now, date.value)

        clock.hasCountdown = false
        XCTAssertFalse(clock.isRunning)
        clock.stop()
        clock.hasCountdown = true
        XCTAssertFalse(clock.isRunning, "the panel is closed")
    }
}

final class ReschedulerTests: XCTestCase {
    func testReplacementAndCancellationReleaseCapturedObjectsBeforeTheDeadline() {
        let time = ManualTime()
        let queue = Rescheduler(time.schedule)
        weak var replaced: NSObject?
        weak var cancelled: NSObject?
        do {
            let first = NSObject()
            replaced = first
            queue.after(1800) { XCTFail(String(describing: first)) }
        }
        XCTAssertNotNil(replaced)
        do {
            let second = NSObject()
            cancelled = second
            queue.after(1800) { XCTFail(String(describing: second)) }
        }
        XCTAssertNil(replaced)
        queue.cancel()
        XCTAssertNil(cancelled)
        time.advance(by: 1800)
    }

    func testRunningWorkCanScheduleItsSuccessor() {
        let time = ManualTime()
        let queue = Rescheduler(time.schedule)
        var count = 0
        queue.after(1) {
            count += 1
            queue.after(1) { count += 1 }
        }
        time.advance(by: 3)
        XCTAssertEqual(count, 2)
    }
}
