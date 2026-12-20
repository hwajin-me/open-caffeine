@testable import OpenCaffeine
import XCTest

final class UpdateInstallPolicyTests: XCTestCase {
    private func policy(
        hardware: TimeInterval = 120, session: TimeInterval = 120,
        active: Bool = false, shut: Bool = false, dialog: Bool = false
    ) -> Bool {
        UpdateInstallPolicy(
            idle: IdleTime(hardware: hardware, session: session),
            sessionIsActive: active, lidIsShut: shut, dialogIsOpen: dialog
        ).mayInstall
    }

    func testOnlyWhileNobodyUsesTheMacHereOrRemotely() {
        XCTAssertTrue(policy())
        XCTAssertTrue(policy(active: true))
        XCTAssertFalse(policy(hardware: 119))
        XCTAssertFalse(policy(session: 5))
    }

    func testNotWhileADialogWaitsForAnAnswer() {
        XCTAssertFalse(policy(dialog: true))
    }

    func testAShutLidOnlyMattersDuringASession() {
        XCTAssertTrue(policy(shut: true))
        XCTAssertFalse(policy(active: true, shut: true))
    }
}
