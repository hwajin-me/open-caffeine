@testable import OpenCaffeine
import XCTest

final class LidTransitionTests: XCTestCase {
    func testClosingAnOpenLidCounts() {
        var lid = LidTransition(closed: false)
        XCTAssertTrue(lid.justClosed(true))
    }

    /// macOS sends the same message when only the "causes sleep" bit changes; acting
    /// on it would blank the screen long after the lid was shut.
    func testNewsAboutALidAlreadyShutDoesNot() {
        var lid = LidTransition(closed: false)
        _ = lid.justClosed(true)
        XCTAssertFalse(lid.justClosed(true))
    }

    func testALidShutFromTheStartDoesNot() {
        var lid = LidTransition(closed: true)
        XCTAssertFalse(lid.justClosed(true))
    }

    func testReopeningArmsItAgain() {
        var lid = LidTransition(closed: true)
        XCTAssertFalse(lid.justClosed(false))
        XCTAssertTrue(lid.justClosed(true))
    }
}
