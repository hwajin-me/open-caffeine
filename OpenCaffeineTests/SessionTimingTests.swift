@testable import OpenCaffeine
import XCTest

/// How long a session lasts across sleep, clock changes, and extensions.
final class SessionTimingTests: XCTestCase {
    private let assertion = MockSleepAssertion()
    private let wall = MutableClock(now: Date(timeIntervalSince1970: 100_000))
    /// Real time, which neither sleep nor a clock change disturbs.
    private var elapsed: TimeInterval = 500
    private lazy var session = CaffeineSession(
        assertion: assertion,
        clock: wall.now,
        elapsedClock: { [unowned self] in elapsed }
    )

    private func pass(_ seconds: TimeInterval) {
        elapsed += seconds
        wall.currentDate += seconds
    }

    private var remaining: TimeInterval? { session.state.remaining(now: wall.now()) }

    // MARK: Waking and clock changes

    func testASessionThatRanOutDuringSleepEndsOnWake() throws {
        try session.start(.minutes(30))
        pass(3600)
        session.reevaluate()
        XCTAssertEqual(session.state, .idle)
        XCTAssertFalse(assertion.isActive)
    }

    func testASessionWithTimeLeftGoesOnAfterWaking() throws {
        try session.start(.minutes(30))
        pass(600)
        session.reevaluate()
        XCTAssertEqual(remaining, 1200)
        XCTAssertTrue(assertion.isActive)
        XCTAssertEqual(assertion.acquireCount, 1)
    }

    /// The timer stood still during sleep, so it has to be set to the time left.
    func testTheTimerIsSetToTheTimeLeft() throws {
        try session.start(.minutes(30))
        pass(1800 - 0.05)
        session.reevaluate()
        XCTAssertTrue(session.state.isActive)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(session.state, .idle)
    }

    func testABackwardClockChangeDoesNotExtendTheSession() throws {
        try session.start(.minutes(30))
        pass(600)
        wall.currentDate -= 7200
        session.reevaluate()
        XCTAssertEqual(remaining, 1200)
        pass(1200)
        session.reevaluate()
        XCTAssertEqual(session.state, .idle)
    }

    func testAForwardClockChangeDoesNotEndTheSessionEarly() throws {
        try session.start(.minutes(30))
        pass(600)
        wall.currentDate += 7200
        session.reevaluate()
        XCTAssertEqual(remaining, 1200)
    }

    func testForeverAndIdleAreLeftAlone() throws {
        session.reevaluate()
        XCTAssertEqual(session.state, .idle)
        try session.start(.forever)
        let before = session.state
        pass(1_000_000)
        session.reevaluate()
        XCTAssertEqual(session.state, before)
    }

    func testTheRealClockKeepsRunning() throws {
        let real = CaffeineSession(assertion: assertion)
        try real.start(.custom(seconds: 0.05))
        Thread.sleep(forTimeInterval: 0.1)
        real.reevaluate()
        XCTAssertEqual(real.state, .idle)
    }

    // MARK: Extending

    func testExtendingAddsTimeWithoutTouchingTheAssertion() throws {
        try session.start(.minutes(30))
        pass(900)
        XCTAssertTrue(session.extend(by: 1800))
        XCTAssertEqual(remaining, 2700)
        XCTAssertEqual(session.state.progressShown(now: wall.now()), 0.75, accuracy: 0.001)
        XCTAssertEqual(assertion.acquireCount, 1)
        XCTAssertEqual(assertion.releaseCount, 0)
    }

    func testExtendingMovesTheExpiry() throws {
        try session.start(.custom(seconds: 0.1))
        session.extend(by: 0.4)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        XCTAssertTrue(session.state.isActive, "the old expiry is gone")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(session.state, .idle)
    }

    func testExtendingStopsAtTheLongestCustomLength() throws {
        let sevenDays: TimeInterval = 7 * 24 * 3600
        try session.start(.custom(seconds: sevenDays - 60))
        XCTAssertTrue(session.canExtend)
        XCTAssertTrue(session.extend(by: 3600))
        XCTAssertEqual(remaining, sevenDays)
        XCTAssertFalse(session.canExtend)
        XCTAssertFalse(session.extend(by: 3600))
        XCTAssertEqual(remaining, sevenDays)
    }

    func testThereIsNothingToExtendWhenIdleOrForever() throws {
        XCTAssertFalse(session.canExtend)
        XCTAssertFalse(session.extend(by: 60))
        XCTAssertEqual(session.state, .idle)
        try session.start(.forever)
        let before = session.state
        XCTAssertFalse(session.canExtend)
        XCTAssertFalse(session.extend(by: 60))
        XCTAssertEqual(session.state, before)
    }

    func testExtendingByNothingOrLessIsIgnored() throws {
        try session.start(.minutes(30))
        XCTAssertFalse(session.extend(by: 0))
        XCTAssertFalse(session.extend(by: -60))
        XCTAssertEqual(remaining, 1800)
    }

    func testASessionThatAlreadyRanOutIsNotRevived() throws {
        try session.start(.minutes(30))
        pass(3600)
        XCTAssertFalse(session.extend(by: 7200))
        XCTAssertEqual(session.state, .idle)
    }

    // MARK: Going on after an update

    func testASessionGoesOnInAnotherProcess() throws {
        XCTAssertNil(session.resumable)
        try session.start(.minutes(30))
        pass(600)
        let record = try XCTUnwrap(session.resumable)
        XCTAssertEqual(record, ResumableSession(duration: .minutes(30), elapsed: 600))
        let next = CaffeineSession(assertion: assertion, clock: wall.now, elapsedClock: { [unowned self] in elapsed })
        try next.start(record.duration, elapsed: record.elapsed)
        XCTAssertEqual(next.state.remaining(now: wall.now()), 1200)
        pass(1200)
        next.reevaluate()
        XCTAssertEqual(next.state, .idle)
    }
}
