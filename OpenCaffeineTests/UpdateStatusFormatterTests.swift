@testable import OpenCaffeine
import XCTest

final class UpdateStatusFormatterTests: XCTestCase {
    func testSaysWhenNoCheckHasRun() {
        XCTAssertEqual(UpdateStatusFormatter.lastChecked(nil), "Not checked for updates yet")
    }

    func testAReadyUpdateReplacesTheLastCheck() {
        XCTAssertEqual(
            UpdateStatusFormatter.status(readyVersion: "2.0", lastCheck: nil), "Version 2.0 is ready to install"
        )
        XCTAssertEqual(
            UpdateStatusFormatter.status(readyVersion: nil, lastCheck: nil), "Not checked for updates yet"
        )
    }

    func testShowsTheDateAndTimeOfTheLastCheck() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let text = UpdateStatusFormatter.lastChecked(
            Date(timeIntervalSince1970: 1_700_000_000), locale: Locale(identifier: "en_US"), timeZone: utc
        )
        XCTAssertTrue(text.hasPrefix("Last checked Nov 14, 2023"), text)
        XCTAssertTrue(text.contains("10:13"), text)
    }
}
