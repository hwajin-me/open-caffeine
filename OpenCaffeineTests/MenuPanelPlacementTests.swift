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

    // MARK: Space for the shadow

    func testTheWindowSurroundsTheCardWithoutReachingTheMenuBar() {
        let space = MenuPanelPlacement.shadowSpace
        let windowSize = CGSize(width: 320 + space.left + space.right, height: 500 + space.top + space.bottom)
        XCTAssertEqual(MenuPanelPlacement.cardSize(in: windowSize), CGSize(width: 320, height: 500))

        let button = CGRect(x: 800, y: 1000, width: 30, height: 24)
        let card = MenuPanelPlacement.origin(
            below: button, panelSize: CGSize(width: 320, height: 500), visibleFrame: nil
        )
        let window = CGRect(origin: MenuPanelPlacement.windowOrigin(forCardAt: card), size: windowSize)
        XCTAssertEqual(window.minX + space.left, card.x)
        XCTAssertEqual(window.minY + space.bottom, card.y)
        XCTAssertLessThanOrEqual(window.maxY, button.minY)
    }

    func testOnlyTheCardItselfCountsAsThePanel() {
        let space = MenuPanelPlacement.shadowSpace
        let windowSize = CGSize(width: 320 + space.left + space.right, height: 500 + space.top + space.bottom)
        let inside = CGPoint(x: space.left + 1, y: space.bottom + 1)
        XCTAssertTrue(MenuPanelPlacement.cardContains(inside, windowSize: windowSize))
        XCTAssertFalse(MenuPanelPlacement.cardContains(CGPoint(x: 5, y: 200), windowSize: windowSize))
        XCTAssertFalse(MenuPanelPlacement.cardContains(CGPoint(x: 200, y: 5), windowSize: windowSize))
    }

    func testOnlyAScreenTooShortForTheCardLimitsItsHeight() {
        let screen = CGRect(x: 0, y: 40, width: 800, height: 500)
        XCTAssertNil(MenuPanelPlacement.limitedHeight(forCardHeight: 500, visibleFrame: screen))
        XCTAssertEqual(MenuPanelPlacement.limitedHeight(forCardHeight: 546, visibleFrame: screen), 500)
        XCTAssertNil(MenuPanelPlacement.limitedHeight(forCardHeight: 546, visibleFrame: nil))
    }
}
