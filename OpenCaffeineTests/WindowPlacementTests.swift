@testable import OpenCaffeine
import XCTest

final class WindowPlacementTests: XCTestCase {
    private let laptop = CGRect(x: 0, y: 60, width: 1440, height: 800)
    private let external = CGRect(x: 1440, y: 0, width: 2560, height: 1400)
    private let size = CGSize(width: 720, height: 640)

    private func rescue(_ origin: CGPoint, screens: [CGRect], size: CGSize? = nil) -> CGRect? {
        WindowPlacement.rescuedFrame(
            for: CGRect(origin: origin, size: size ?? self.size), screens: screens, preferred: screens.first
        )
    }

    func testAVisibleWindowStays() {
        XCTAssertNil(rescue(CGPoint(x: 100, y: 100), screens: [laptop]))
        XCTAssertNil(rescue(CGPoint(x: 2000, y: 300), screens: [laptop, external]))
    }

    func testAWindowOnAMissingDisplayMovesToTheCenter() {
        XCTAssertEqual(
            rescue(CGPoint(x: 2000, y: 300), screens: [laptop]),
            CGRect(x: 360, y: 140, width: 720, height: 640)
        )
    }

    func testPartlyVisibleWindows() {
        // Enough of the top edge left to grab.
        XCTAssertNil(rescue(CGPoint(x: 1340, y: 100), screens: [laptop]))
        XCTAssertNotNil(rescue(CGPoint(x: 1341, y: 100), screens: [laptop]))
        // The bottom shows, but the title bar is above the screen.
        XCTAssertNotNil(rescue(CGPoint(x: 100, y: 400), screens: [laptop]))
        // Slightly under the menu bar is fine.
        XCTAssertNil(rescue(CGPoint(x: 100, y: 230), screens: [laptop]))
    }

    func testAWindowLargerThanTheScreenShrinksAndKeepsItsLeftEdgeVisible() {
        let small = CGRect(x: 10, y: 20, width: 600, height: 500)
        XCTAssertEqual(
            rescue(CGPoint(x: 5000, y: 0), screens: [small]),
            CGRect(x: 10, y: 20, width: 720, height: 500)
        )
    }

    func testFallsBackToTheFirstScreenAndCopesWithNone() {
        let frame = CGRect(origin: CGPoint(x: 9000, y: 0), size: size)
        XCTAssertEqual(
            WindowPlacement.rescuedFrame(for: frame, screens: [laptop], preferred: nil)?.minX, 360
        )
        XCTAssertNil(WindowPlacement.rescuedFrame(for: frame, screens: [], preferred: nil))
    }
}
