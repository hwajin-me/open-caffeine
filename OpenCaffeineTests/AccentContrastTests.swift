@testable import OpenCaffeine
import SwiftUI
import XCTest

final class AccentContrastTests: XCTestCase {
    private func color(_ red: Float, _ green: Float, _ blue: Float) -> Color.Resolved {
        Color.Resolved(red: red / 255, green: green / 255, blue: blue / 255)
    }

    func testWhiteContrastMatchesWCAG() {
        XCTAssertEqual(AccentContrast.whiteContrast(on: color(0, 0, 0)), 21, accuracy: 0.01)
        XCTAssertEqual(AccentContrast.whiteContrast(on: color(255, 255, 255)), 1, accuracy: 0.01)
        XCTAssertEqual(AccentContrast.whiteContrast(on: color(0, 122, 255)), 4.02, accuracy: 0.02)
    }

    func testLightAccentsGetDarkText() {
        XCTAssertTrue(AccentContrast.needsDarkText(on: color(255, 198, 0)))  // yellow
        XCTAssertTrue(AccentContrast.needsDarkText(on: color(98, 186, 70)))  // green
        XCTAssertTrue(AccentContrast.needsDarkText(on: color(247, 130, 27)))  // orange
    }

    func testOtherAccentsKeepWhiteText() {
        XCTAssertFalse(AccentContrast.needsDarkText(on: color(0, 122, 255)))  // blue
        XCTAssertFalse(AccentContrast.needsDarkText(on: color(149, 61, 150)))  // purple
        XCTAssertFalse(AccentContrast.needsDarkText(on: color(140, 140, 140)))  // graphite
    }
}
