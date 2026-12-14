@testable import OpenCaffeine
import XCTest

final class LowBatteryHandlerTests: XCTestCase {
    private let notifier = MockUserNotifier()
    private let alert = MockUserAlerter()
    private let session = CaffeineSession(assertion: MockSleepAssertion())
    private lazy var handler = LowBatteryHandler(session: session, notifier: notifier, alert: alert)
    private let low = LowBattery(percent: 14, limit: 20)
    private let lowAtStart = LowBattery(percent: 14, limit: 20, justStarted: true)

    func testEndsTheSessionAndSaysSo() throws {
        try session.start(.forever)
        handler.batteryIsLow(low)
        XCTAssertFalse(session.state.isActive)
        XCTAssertEqual(notifier.posts.map(\.body), [
            "The session ended. Your battery is at 14%, below your 20% limit."
        ])
        XCTAssertEqual(alert.titles, [])
    }

    /// Readings keep coming while the battery is low; so do ones after a user's stop.
    func testSaysNothingWithoutASession() throws {
        handler.batteryIsLow(low)
        try session.start(.forever)
        session.stop()
        handler.batteryIsLow(low)
        XCTAssertEqual(notifier.posts.count, 0)
        XCTAssertEqual(notifier.prompts, 0)
    }

    // MARK: A session the user just asked for

    func testARefusedStartIsExplainedByANotification() throws {
        try session.start(.forever)
        handler.batteryIsLow(lowAtStart)
        XCTAssertFalse(session.state.isActive)
        XCTAssertEqual(notifier.posts.map(\.title), ["Battery too low to keep your Mac awake"])
        XCTAssertEqual(alert.titles, [])
    }

    func testARefusedStartIsExplainedByAnAlertWhenNotificationsAreOff() throws {
        for permission in [NotificationPermission.denied, .notAsked] {
            notifier.currentPermission = permission
            try session.start(.forever)
            handler.batteryIsLow(lowAtStart)
        }
        XCTAssertEqual(alert.titles.count, 2)
        XCTAssertEqual(notifier.posts.count, 0)
        XCTAssertEqual(notifier.prompts, 0, "one message at a time")
    }

    // MARK: Permission

    func testSettingALimitAsksForPermission() {
        notifier.currentPermission = .notAsked
        handler.limitWasSet()
        XCTAssertEqual(notifier.prompts, 1)
        notifier.answer(true)
        handler.limitWasSet()
        XCTAssertEqual(notifier.prompts, 1, "already answered")
        XCTAssertEqual(notifier.posts.count, 0)
    }

    /// A limit set before this feature existed: ask when there is something to say.
    func testAsksBeforeTheFirstNotification() throws {
        notifier.currentPermission = .notAsked
        try session.start(.forever)
        handler.batteryIsLow(low)
        XCTAssertEqual(notifier.posts.count, 0)
        notifier.answer(true)
        XCTAssertEqual(notifier.posts.count, 1)
    }

    func testRaisingTheLimitAboveTheChargeAsksOnce() throws {
        notifier.currentPermission = .notAsked
        try session.start(.forever)
        handler.batteryIsLow(low)
        handler.limitWasSet()
        XCTAssertEqual(notifier.prompts, 1)
        notifier.answer(true)
        XCTAssertEqual(notifier.posts.count, 1)
    }

    func testLimitFromAnotherMacEndsTheSessionWithoutAsking() throws {
        var remote = low
        remote.limitCameFromAnotherMac = true
        notifier.currentPermission = .notAsked
        try session.start(.forever)
        handler.batteryIsLow(remote)
        XCTAssertFalse(session.state.isActive)
        XCTAssertEqual(notifier.prompts, 0)
        XCTAssertEqual(notifier.posts.count, 0)
        notifier.currentPermission = .allowed
        try session.start(.forever)
        handler.batteryIsLow(remote)
        XCTAssertEqual(notifier.posts.count, 1)
    }

    func testStaysQuietWhenPermissionIsRefused() throws {
        notifier.currentPermission = .notAsked
        try session.start(.forever)
        handler.batteryIsLow(low)
        notifier.answer(false)
        XCTAssertEqual(notifier.posts.count, 0)
        XCTAssertEqual(alert.titles, [], "the session ended in the background: no interruption")
    }

    // MARK: At launch

    func testASkippedLaunchSessionIsMentionedOnlyIfAlreadyAllowed() {
        handler.launchSessionSkipped(low)
        XCTAssertEqual(notifier.posts.map(\.title), ["No session was started"])
        notifier.currentPermission = .notAsked
        handler.launchSessionSkipped(low)
        XCTAssertEqual(notifier.posts.count, 1)
        XCTAssertEqual(notifier.prompts, 0, "never ask at launch")
    }
}
