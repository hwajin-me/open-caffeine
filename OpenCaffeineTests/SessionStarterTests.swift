@testable import OpenCaffeine
import XCTest

final class SessionStarterTests: XCTestCase {
    private let assertion = MockSleepAssertion()
    private let alert = MockUserAlerter()
    private lazy var session = CaffeineSession(assertion: assertion)
    private lazy var starter = SessionStarter(session: session, alert: alert)

    func testStartsQuietly() {
        XCTAssertTrue(starter.start(.minutes(5)))
        XCTAssertTrue(session.state.isActive)
        XCTAssertEqual(alert.titles, [])
    }

    func testHotKeyCannotStartDuringRemovalButWorksAfterFailure() {
        session.removalInProgress = true
        XCTAssertFalse(starter.start(.forever))
        XCTAssertEqual(assertion.acquireCount, 0)
        XCTAssertTrue(alert.titles.isEmpty)
        session.removalInProgress = false
        XCTAssertTrue(starter.start(.forever))
    }

    func testTellsTheUserWhenNothingStarted() {
        assertion.acquireError = NSError(domain: "test", code: 1)
        XCTAssertFalse(starter.start(.minutes(5)))
        XCTAssertFalse(session.state.isActive)
        XCTAssertEqual(alert.titles, ["Couldn't keep your Mac awake"])
    }

    func testTellsTheUserTheOldSessionGoesOn() {
        starter.start(.forever)
        assertion.acquireError = NSError(domain: "test", code: 1)
        XCTAssertFalse(starter.start(.minutes(5)))
        XCTAssertTrue(session.state.isActive)
        XCTAssertEqual(alert.titles, ["Couldn't change the session"])
    }
}
