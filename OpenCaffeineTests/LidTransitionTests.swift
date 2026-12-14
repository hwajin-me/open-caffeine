@testable import OpenCaffeine
import XCTest

final class LidTransitionTests: XCTestCase {
    func testClosingAnOpenLidCounts() {
        var lid = LidTransition(closed: false)
        XCTAssertTrue(lid.moved(toClosed: true))
    }

    /// macOS sends the same message when only the "causes sleep" bit changes; acting
    /// on it would blank the screen long after the lid was shut.
    func testNewsAboutALidAlreadyShutDoesNot() {
        var lid = LidTransition(closed: false)
        _ = lid.moved(toClosed: true)
        XCTAssertFalse(lid.moved(toClosed: true))
    }

    func testALidShutFromTheStartDoesNot() {
        var lid = LidTransition(closed: true)
        XCTAssertFalse(lid.moved(toClosed: true))
    }

    func testOpeningCountsToo() {
        var lid = LidTransition(closed: true)
        XCTAssertTrue(lid.moved(toClosed: false))
        XCTAssertFalse(lid.moved(toClosed: false))
        XCTAssertTrue(lid.moved(toClosed: true))
    }
}
