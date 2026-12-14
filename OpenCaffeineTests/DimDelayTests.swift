@testable import OpenCaffeine
import XCTest

final class DimDelayTests: XCTestCase {
    func testLabelsAndLengths() {
        XCTAssertEqual(DimDelay.allCases.map(\.rawValue), [1, 2, 5, 10, 15, 30])
        XCTAssertEqual(DimDelay.one.label, "1 minute")
        XCTAssertEqual(DimDelay.ten.label, "10 minutes")
        XCTAssertEqual(DimDelay.ten.timeInterval, 600)
    }

    func testAnUnknownStoredDelayFallsBackToTheDefault() {
        let store = TestDefaults()
        defer { store.remove() }
        store.defaults.set(0, forKey: "dimDelayMinutes")
        XCTAssertEqual(AppSettings(defaults: store.defaults).dimDelay, DimDelay.defaultDelay)
    }
}
