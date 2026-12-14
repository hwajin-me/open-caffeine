@testable import OpenCaffeine
import XCTest

final class MenuPanelPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 50, width: 1440, height: 820)
    private let panel = CGSize(width: 320, height: 480)

    func testCentersUnderTheButton() {
        XCTAssertEqual(origin(buttonX: 700), CGPoint(x: 700 + 15 - 160, y: 870 - 480 - 6))
    }

    func testStaysInsideTheRightEdge() {
        XCTAssertEqual(origin(buttonX: 1400).x, 1440 - 320 - 8)
    }

    func testStaysInsideTheLeftEdge() {
        XCTAssertEqual(origin(buttonX: 10).x, 8)
    }

    func testUsesTheScreenTheButtonIsOn() {
        let second = CGRect(x: -1200, y: 300, width: 1200, height: 700)
        let origin = MenuPanelPlacement.origin(
            below: CGRect(x: -40, y: 1000, width: 30, height: 24), panelSize: panel, visibleFrame: second
        )
        XCTAssertEqual(origin, CGPoint(x: -320 - 8, y: 1000 - 480 - 6))
    }

    func testScreenSmallerThanThePanelShowsItsTopLeft() {
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 300)
        let origin = MenuPanelPlacement.origin(
            below: CGRect(x: 100, y: 300, width: 30, height: 24), panelSize: panel, visibleFrame: tiny
        )
        XCTAssertEqual(origin, CGPoint(x: 8, y: 300 - 480))
    }

    func testShortScreenLiftsThePanelOffTheBottom() {
        let short = CGRect(x: 0, y: 0, width: 1440, height: 483)
        let origin = MenuPanelPlacement.origin(
            below: CGRect(x: 700, y: 483, width: 30, height: 24), panelSize: panel, visibleFrame: short
        )
        XCTAssertEqual(origin.y, 0)
    }

    func testWithoutAScreenItJustCenters() {
        let origin = MenuPanelPlacement.origin(
            below: CGRect(x: 0, y: 870, width: 30, height: 24), panelSize: panel, visibleFrame: nil
        )
        XCTAssertEqual(origin, CGPoint(x: 15 - 160, y: 384))
    }

    private func origin(buttonX: CGFloat) -> CGPoint {
        MenuPanelPlacement.origin(
            below: CGRect(x: buttonX, y: 870, width: 30, height: 24), panelSize: panel, visibleFrame: screen
        )
    }
}
