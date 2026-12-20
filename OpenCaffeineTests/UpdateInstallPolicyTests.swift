@testable import OpenCaffeine
import XCTest

final class UpdateInstallPolicyTests: XCTestCase {
    private func policy(
        hardware: TimeInterval = 120, session: TimeInterval = 120, dialog: Bool = false
    ) -> Bool {
        UpdateInstallPolicy(
            idle: IdleTime(hardware: hardware, session: session), dialogIsOpen: dialog
        ).mayInstall
    }

    func testOnlyWhileNobodyUsesTheMacHereOrRemotely() {
        XCTAssertTrue(policy())
        XCTAssertFalse(policy(hardware: 119))
        XCTAssertFalse(policy(session: 5))
    }

    func testNotWhileADialogWaitsForAnAnswer() {
        XCTAssertFalse(policy(dialog: true))
    }
}
