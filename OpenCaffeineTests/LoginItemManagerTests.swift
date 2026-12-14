@testable import OpenCaffeine
import XCTest

@MainActor
final class LoginItemManagerTests: XCTestCase {
    private let service = FakeLoginItemService()
    private lazy var manager = LoginItemManager(service: service)

    func testTurningOnRegistersOnce() {
        XCTAssertTrue(manager.sync(enabled: true))
        XCTAssertEqual(service.state, .enabled)
        XCTAssertTrue(manager.sync(enabled: true))
        XCTAssertEqual(service.registerCount, 1)
        XCTAssertFalse(manager.needsApproval)
    }

    func testTurningOffUnregistersOnce() {
        service.state = .enabled
        XCTAssertTrue(manager.sync(enabled: false))
        XCTAssertEqual(service.state, .notRegistered)
        XCTAssertTrue(manager.sync(enabled: false))
        XCTAssertEqual(service.unregisterCount, 1)
    }

    /// Otherwise it would still start at login once approved.
    func testTurningOffAlsoWithdrawsOneThatWaitsForApproval() {
        service.state = .waitingForApproval
        XCTAssertTrue(manager.sync(enabled: false))
        XCTAssertEqual(service.state, .notRegistered)
    }

    /// macOS throws when the user has to approve the login item first.
    func testWaitingForApprovalIsNotAFailure() {
        service.registerError = LoginItemTestError.boom
        service.stateAfterError = .waitingForApproval
        XCTAssertTrue(manager.sync(enabled: true))
        XCTAssertTrue(manager.needsApproval)
        XCTAssertTrue(manager.sync(enabled: true))
        XCTAssertEqual(service.registerCount, 1, "asking again wouldn't help")
    }

    func testReportsFailures() {
        service.registerError = LoginItemTestError.boom
        XCTAssertFalse(manager.sync(enabled: true))
        service.state = .enabled
        service.unregisterError = LoginItemTestError.boom
        XCTAssertFalse(manager.sync(enabled: false))
    }
}

enum LoginItemTestError: Error { case boom }

final class FakeLoginItemService: LoginItemControlling {
    var state = LoginItemState.notRegistered
    var registerError: Error?
    var unregisterError: Error?
    var stateAfterError: LoginItemState?
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0

    func register() throws {
        registerCount += 1
        if let registerError {
            state = stateAfterError ?? state
            throw registerError
        }
        state = .enabled
    }

    func unregister() throws {
        unregisterCount += 1
        if let unregisterError { throw unregisterError }
        state = .notRegistered
    }
}
