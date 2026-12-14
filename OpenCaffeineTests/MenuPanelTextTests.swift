@testable import OpenCaffeine
import XCTest

final class MenuPanelTextTests: XCTestCase {
    private let locale = Locale(identifier: "en_GB")
    private var calendar = Calendar(identifier: .gregorian)
    /// Monday 14 December 2026, 17:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_267_600)

    override func setUpWithError() throws {
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
    }

    private func detail(_ duration: CaffeineDuration) -> String {
        MenuPanelText.detail(
            for: .active(duration: duration, startedAt: now), now: now, calendar: calendar, locale: locale
        )
    }

    func testHeadline() {
        let running = SessionState.active(duration: .hours(1), startedAt: now)
        XCTAssertEqual(MenuPanelText.headline(for: .idle, now: now, hideSeconds: false), "Idle")
        XCTAssertEqual(MenuPanelText.headline(for: running, now: now, hideSeconds: false), "1:00:00")
        XCTAssertEqual(MenuPanelText.headline(for: running, now: now, hideSeconds: true), "1:00")
    }

    func testDetailWithoutAnEnd() {
        XCTAssertEqual(MenuPanelText.detail(for: .idle, now: now), "Click the cup to stay awake")
        XCTAssertEqual(detail(.forever), "Awake with no time limit")
    }

    func testDetailSaysWhenTheSessionEnds() {
        XCTAssertEqual(detail(.hours(1)), "Awake until 18:00")
        XCTAssertEqual(detail(.hours(12)), "Awake until tomorrow, 05:00")
        XCTAssertEqual(detail(.custom(seconds: 2 * 86_400)), "Awake until Wednesday, 17:00")
        XCTAssertEqual(detail(.custom(seconds: 7 * 86_400)), "Awake until 21 Dec, 17:00")
    }

    func testASessionThatJustRanOutOverMidnightStillReadsWell() {
        let state = SessionState.active(duration: .hours(1), startedAt: now)
        XCTAssertEqual(
            MenuPanelText.detail(
                for: state, now: now.addingTimeInterval(86_400), calendar: calendar, locale: locale
            ),
            "Awake until 18:00"
        )
    }

    func testEveryLidCaptionHasANoteThatFitsOneLine() {
        let states: [LidSleepState] = [
            .off, .active, .needsApproval, .paused(.lowBattery), .paused(.tooHot), .unavailable, .restoreFailed
        ]
        for state in states {
            let note = MenuPanelText.lidNote(for: state)
            XCTAssertEqual(note == nil, state.caption == nil, "\(state)")
            XCTAssertLessThanOrEqual(note?.count ?? 0, 42, "\(state)")
        }
        XCTAssertEqual(MenuPanelText.lidNote(for: .paused(.lowBattery)), "Paused: battery below 20%")
    }
}
