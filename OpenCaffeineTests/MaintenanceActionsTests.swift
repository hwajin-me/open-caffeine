@testable import OpenCaffeine
import XCTest

final class MaintenanceActionsTests: XCTestCase {
    func testHelperStatesSayWhatToDo() {
        XCTAssertEqual(LidHelperState.installed.text, "Installed and allowed.")
        XCTAssertTrue(LidHelperState.installing.text.contains("Installing"))
        XCTAssertTrue(LidHelperState.failed.text.contains("try again"))
        XCTAssertTrue(LidHelperState.needsApproval.text.contains("Login Items"))
        XCTAssertTrue(LidHelperState.notInstalled.text.contains("Not installed"))
    }

    func testDefaultsDoNothing() {
        let actions = MaintenanceActions()
        actions.removeApp()
        XCTAssertNil(actions.reinstallHelper)
        XCTAssertNil(actions.helperState())
    }
}
