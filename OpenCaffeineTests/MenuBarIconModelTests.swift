@testable import OpenCaffeine
import XCTest

final class MenuBarIconModelTests: XCTestCase {
    func testTitleEmptyWhenInactive() {
        XCTAssertEqual(
            MenuBarIconModel.title(isActive: false, showCountdown: true, hideSeconds: false, remaining: 300),
            ""
        )
    }

    func testTitleEmptyWhenCountdownDisabled() {
        XCTAssertEqual(
            MenuBarIconModel.title(isActive: true, showCountdown: false, hideSeconds: false, remaining: 300),
            ""
        )
    }

    func testTitleShowsCountdownWhenActiveAndEnabled() {
        let expected = " " + CountdownFormatter.string(remaining: 300, hideSeconds: false)
        XCTAssertEqual(
            MenuBarIconModel.title(isActive: true, showCountdown: true, hideSeconds: false, remaining: 300),
            expected
        )
    }

    func testTitleOmitsSecondsWhenHidden() {
        XCTAssertEqual(
            MenuBarIconModel.title(isActive: true, showCountdown: true, hideSeconds: true, remaining: 5400),
            " 1:30"
        )
    }

    // MARK: Icon

    func testIconFollowsTheSessionState() {
        let active = SessionState.active(duration: .forever, startedAt: Date())
        for style in MenuBarIconStyle.allCases {
            XCTAssertEqual(MenuBarIconModel.icon(style: style, state: .idle), MenuBarIcon(style: style, isAwake: false))
            XCTAssertEqual(MenuBarIconModel.icon(style: style, state: active), MenuBarIcon(style: style, isAwake: true))
        }
    }

    func testIconStaysEqualWhileTheCountdownRuns() {
        let early = SessionState.active(duration: .minutes(5), startedAt: Date())
        let late = SessionState.active(duration: .minutes(5), startedAt: Date(timeIntervalSinceNow: -200))
        XCTAssertEqual(
            MenuBarIconModel.icon(style: .macBook, state: early), MenuBarIconModel.icon(style: .macBook, state: late)
        )
    }

    /// The menu-bar button updates from this publisher, so it must deliver each
    /// change in the same call that made it, whatever ended the session.
    func testSessionPublishesTheAwakeIconImmediately() throws {
        let session = CaffeineSession(assertion: MockSleepAssertion())
        var icons: [MenuBarIcon] = []
        let observer = session.$state.sink { icons.append(MenuBarIconModel.icon(style: .dot, state: $0)) }
        defer { observer.cancel() }

        XCTAssertEqual(icons.map(\.isAwake), [false])
        try session.start(.forever)
        XCTAssertEqual(icons.map(\.isAwake), [false, true])
        session.stop(reason: .lowBattery)
        XCTAssertEqual(icons.map(\.isAwake), [false, true, false])
    }

    func testAccessibilityValueSaysWhetherTheMacIsKeptAwake() {
        XCTAssertEqual(MenuBarIconModel.accessibilityLabel, "Open Caffeine")
        XCTAssertEqual(MenuBarIconModel.accessibilityValue(isActive: true), "Keeping your Mac awake")
        XCTAssertEqual(MenuBarIconModel.accessibilityValue(isActive: false), "Idle, your Mac can sleep")
        XCTAssertEqual(
            MenuBarIconModel.accessibilityValue(isActive: true, remaining: 3599),
            "Keeping your Mac awake, 1 hour left"
        )
        XCTAssertEqual(
            MenuBarIconModel.accessibilityValue(isActive: true, remaining: 3661),
            "Keeping your Mac awake, 1 hour, 2 minutes left"
        )
        XCTAssertEqual(
            MenuBarIconModel.accessibilityValue(isActive: true, remaining: -5), "Keeping your Mac awake, 0 minutes left"
        )
    }

    // MARK: Refresh schedule

    func testNoRefreshWhenTheTitleCannotChange() {
        XCTAssertNil(schedule(isActive: false, showCountdown: true, hideSeconds: false, remaining: 300))
        XCTAssertNil(schedule(isActive: true, showCountdown: false, hideSeconds: false, remaining: 300))
        XCTAssertNil(schedule(isActive: true, showCountdown: true, hideSeconds: false, remaining: nil))
    }

    func testRefreshesWhenTheShownSecondChanges() throws {
        // "5:00" is shown until 299.5 seconds remain.
        let refresh = try XCTUnwrap(schedule(isActive: true, showCountdown: true, hideSeconds: false, remaining: 300))
        XCTAssertEqual(refresh.delay, 0.5 + MenuBarIconModel.boundaryLeeway, accuracy: 0.0001)
        XCTAssertEqual(refresh.interval, 1)
    }

    /// Whatever the starting phase, and however late macOS fires within the
    /// tolerance, every second is shown exactly once.
    func testNoSecondIsSkippedOrRepeated() throws {
        for remaining in [60, 59.9, 59.51, 59.5, 59.49, 59.1] as [TimeInterval] {
            let refresh = try XCTUnwrap(
                schedule(isActive: true, showCountdown: true, hideSeconds: false, remaining: remaining)
            )
            let first = Int(remaining.rounded())
            for tick in 0..<50 {
                let late = tick.isMultiple(of: 2) ? refresh.tolerance : 0
                let left = remaining - refresh.delay - Double(tick) * refresh.interval - late
                XCTAssertEqual(
                    CountdownFormatter.string(remaining: left, hideSeconds: false),
                    CountdownFormatter.string(remaining: TimeInterval(first - 1 - tick), hideSeconds: false),
                    "started at \(remaining), tick \(tick)"
                )
            }
        }
    }

    func testRefreshesOnMinuteBoundariesWhenSecondsHidden() throws {
        let refresh = try XCTUnwrap(schedule(isActive: true, showCountdown: true, hideSeconds: true, remaining: 299.5))
        XCTAssertEqual(refresh.delay, 59.5 + MenuBarIconModel.boundaryLeeway, accuracy: 0.0001)
        XCTAssertEqual(refresh.interval, 60)
        XCTAssertEqual(refresh.tolerance, 1)
    }

    func testRefreshWaitsAFullMinuteWhenExactlyOnABoundary() throws {
        let refresh = try XCTUnwrap(schedule(isActive: true, showCountdown: true, hideSeconds: true, remaining: 300))
        XCTAssertEqual(refresh.delay, 60 + MenuBarIconModel.boundaryLeeway, accuracy: 0.0001)
    }

    func testScheduledRefreshesLandOnEachNewMinute() throws {
        let remaining: TimeInterval = 299.5
        let refresh = try XCTUnwrap(
            schedule(isActive: true, showCountdown: true, hideSeconds: true, remaining: remaining)
        )
        XCTAssertEqual(hiddenSecondsTitle(remaining: remaining), " 0:05")
        XCTAssertEqual(hiddenSecondsTitle(remaining: remaining - refresh.delay), " 0:04")
        XCTAssertEqual(hiddenSecondsTitle(remaining: remaining - refresh.delay - refresh.interval), " 0:03")
    }

    func testVoiceOverKeepsHiddenCountdownCurrentWithoutSecondTicks() throws {
        let refresh = try XCTUnwrap(MenuBarIconModel.refreshSchedule(
            isActive: true, showCountdown: false, hideSeconds: false, remaining: 150, voiceOver: true
        ))
        XCTAssertEqual(refresh.delay, 30 + MenuBarIconModel.boundaryLeeway)
        XCTAssertEqual(refresh.interval, 60)
    }

    private func schedule(
        isActive: Bool,
        showCountdown: Bool,
        hideSeconds: Bool,
        remaining: TimeInterval?
    ) -> MenuBarIconModel.RefreshSchedule? {
        MenuBarIconModel.refreshSchedule(
            isActive: isActive,
            showCountdown: showCountdown,
            hideSeconds: hideSeconds,
            remaining: remaining
        )
    }

    private func hiddenSecondsTitle(remaining: TimeInterval) -> String {
        MenuBarIconModel.title(isActive: true, showCountdown: true, hideSeconds: true, remaining: remaining)
    }
}
