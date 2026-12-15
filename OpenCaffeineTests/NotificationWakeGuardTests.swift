@testable import OpenCaffeine
import XCTest

final class NotificationWakeGuardTests: XCTestCase {
    private final class FakeDisplay: DisplaySleeping {
        var sleeps = 0
        var fails = false
        func sleepDisplayNow() throws {
            sleeps += 1
            if fails { throw CocoaError(.featureUnsupported) }
        }
        func wakeDisplays() {}
    }

    private var started: Int? = 1
    private var idle: TimeInterval = 60
    private var events: UInt64? = 5
    private var now: TimeInterval = 100
    private var online: Set<UInt32> = [1, 2]
    private let display = FakeDisplay()

    private func makeGuard() -> NotificationWakeGuard {
        NotificationWakeGuard(
            session: { [unowned self] in started },
            idleTime: { [unowned self] in
                IdleTime(hardware: idle, session: idle, hardwareEvents: events, sessionEvents: events)
            },
            displays: { [unowned self] in online },
            display: display,
            clock: { [unowned self] in now }
        )
    }

    func testAWakeWithoutInputGoesBackToSleep() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 1)
        XCTAssertTrue(guarding.isWatching)
        now += NotificationWakeGuard.insistWindow
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 2, "another notification later")
    }

    func testNothingWithoutASessionOrBeforeTheDisplaysSlept() {
        let guarding = makeGuard()
        guarding.displaysDidWake()
        started = nil
        guarding.displaysDidSleep()
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 0)
        XCTAssertFalse(guarding.isWatching)
    }

    func testTheUsersInputEndsTheWatch() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        idle = 1
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 0)
        XCTAssertFalse(guarding.isWatching)
    }

    func testAnEndedOrReplacedSessionEndsTheWatch() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        started = nil
        guarding.displaysDidWake()
        XCTAssertFalse(guarding.isWatching)
        started = 1
        guarding.displaysDidSleep()
        started = 2
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 0)
        XCTAssertFalse(guarding.isWatching)
    }

    /// The wake is told more than `inputWindow` after the key that caused it.
    func testInputWhileAsleepCountsEvenIfTheWakeIsToldLate() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        events = 6
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 0)
        XCTAssertFalse(guarding.isWatching)
    }

    func testWithoutCountsTheIdleTimeDecides() {
        events = nil
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 1)
    }

    func testASecondWakeSoonAfterIsSomebodyInsisting() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        guarding.displaysDidWake()
        now += NotificationWakeGuard.insistWindow - 1
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 1)
        XCTAssertFalse(guarding.isWatching)
    }

    func testTheLidOrAConnectedDisplayEndsTheWatch() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        guarding.userIsBack()
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 0)
    }

    func testAFailedSleepEndsTheWatch() {
        let guarding = makeGuard()
        display.fails = true
        guarding.displaysDidSleep()
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 1)
        XCTAssertFalse(guarding.isWatching)
    }

    func testAMonitorPluggedInOrOutEndsTheWatch() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        online.insert(3)
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 0)
        XCTAssertFalse(guarding.isWatching)
    }

    func testANewSessionDoesNotInheritTheLastPutBack() {
        let guarding = makeGuard()
        guarding.displaysDidSleep()
        guarding.displaysDidWake()
        started = 2
        guarding.displaysDidSleep()
        now += 1
        guarding.displaysDidWake()
        XCTAssertEqual(display.sleeps, 2)
    }
}
