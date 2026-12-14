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

    func testLightAccentsStayAndGetDarkText() {
        // Yellow, green, orange.
        for accent in [color(255, 198, 0), color(98, 186, 70), color(247, 130, 27)] {
            let pair = AccentContrast.pair(for: accent)
            XCTAssertEqual(pair.background, accent)
            XCTAssertEqual(pair.text, .black)
            XCTAssertGreaterThan(21 / AccentContrast.whiteContrast(on: accent), AccentContrast.minimumContrast)
        }
    }

    func testMiddlingAccentsAreDarkenedJustEnoughForWhiteText() {
        // Blue, pink, graphite.
        for accent in [color(0, 122, 255), color(247, 79, 158), color(140, 140, 140)] {
            let pair = AccentContrast.pair(for: accent)
            XCTAssertEqual(pair.text, .white)
            XCTAssertEqual(AccentContrast.whiteContrast(on: pair.background), 4.5, accuracy: 0.01)
        }
    }

    func testDarkAccentsStayAndKeepWhiteText() {
        let purple = color(149, 61, 150)
        XCTAssertEqual(AccentContrast.pair(for: purple), .init(background: purple, usesDarkText: false))
    }
}
