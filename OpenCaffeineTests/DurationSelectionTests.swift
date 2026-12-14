@testable import OpenCaffeine
import XCTest

final class DurationSelectionTests: XCTestCase {
    func testIdleShowsTheChosenDuration() {
        XCTAssertEqual(DurationSelection.current(state: .idle, chosen: .hours(2)), .preset(.hours(2)))
    }

    func testARunningSessionWinsOverTheChosenDuration() {
        XCTAssertEqual(DurationSelection.current(state: running(.minutes(5)), chosen: .hours(2)), .preset(.minutes(5)))
        XCTAssertEqual(DurationSelection.current(state: running(.forever), chosen: .hours(2)), .preset(.forever))
    }

    func testACustomSessionSelectsTheCustomChip() throws {
        let typed = try XCTUnwrap(CustomDurationParser.parse("90"))
        XCTAssertEqual(DurationSelection.current(state: running(typed), chosen: .forever), .custom)
        XCTAssertEqual(DurationSelection.current(state: running(.custom(seconds: 42)), chosen: .forever), .custom)
    }

    private func running(_ duration: CaffeineDuration) -> SessionState {
        .active(duration: duration, startedAt: Date())
    }
}
