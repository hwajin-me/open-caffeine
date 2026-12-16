@testable import OpenCaffeine
import XCTest

final class MenuBarIconStyleTests: XCTestCase {
    func testAllCasesHaveDistinctDisplayNames() {
        let names = MenuBarIconStyle.allCases.map(\.displayName)
        XCTAssertEqual(Set(names).count, MenuBarIconStyle.allCases.count)
        XCTAssertFalse(names.contains(where: \.isEmpty))
    }

    func testStoredRawValuesNeverChange() {
        XCTAssertEqual(MenuBarIconStyle.allCases.map(\.rawValue), [
            "macBook", "sunrise", "outlineMug", "outlineToGo", "outlineSaucer",
            "dot", "coffeeType1", "coffeeType2", "coffeeType3"
        ])
    }

    func testMacBookIsTheDefault() {
        XCTAssertEqual(MenuBarIconStyle.defaultStyle, .macBook)
    }

    func testIdMatchesRawValueForEveryCase() {
        for style in MenuBarIconStyle.allCases {
            XCTAssertEqual(style.id, style.rawValue)
        }
    }
}
