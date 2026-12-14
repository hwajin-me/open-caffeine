@testable import OpenCaffeine
import XCTest

@MainActor
final class GeneralSettingsActionsTests: XCTestCase {
    private let store = TestDefaults()

    override func tearDown() {
        store.remove()
        super.tearDown()
    }

    private struct Harness {
        let actions: GeneralSettingsActions
        let settings: AppSettings
        let service: FakeLoginItemService
    }

    private func makeHarness(onDock: @escaping (Bool) -> Void = { _ in }) -> Harness {
        let settings = AppSettings(defaults: store.defaults)
        let service = FakeLoginItemService()
        let actions = GeneralSettingsActions(
            settings: settings,
            loginItem: LoginItemManager(service: service),
            onDockVisibilityChange: onDock
        )
        return Harness(actions: actions, settings: settings, service: service)
    }

    func testSetStartAtLoginEnablesAndSyncsLoginItem() {
        let harness = makeHarness()
        XCTAssertNil(harness.actions.setStartAtLogin(true))
        XCTAssertTrue(harness.settings.startAtLogin)
        XCTAssertEqual(harness.service.registerCount, 1)
    }

    func testSetStartAtLoginDisablesAndSyncsLoginItem() {
        let harness = makeHarness()
        harness.service.state = .enabled
        harness.settings.startAtLogin = true
        XCTAssertNil(harness.actions.setStartAtLogin(false))
        XCTAssertFalse(harness.settings.startAtLogin)
        XCTAssertEqual(harness.service.unregisterCount, 1)
    }

    func testStartAtLoginStaysAsItWasWhenMacOSRefuses() {
        let harness = makeHarness()
        harness.service.registerError = LoginItemTestError.boom
        XCTAssertEqual(harness.actions.setStartAtLogin(true), .couldNotTurnOn)
        XCTAssertFalse(harness.settings.startAtLogin)

        harness.service.state = .enabled
        harness.settings.startAtLogin = true
        harness.service.unregisterError = LoginItemTestError.boom
        XCTAssertEqual(harness.actions.setStartAtLogin(false), .couldNotTurnOff)
        XCTAssertTrue(harness.settings.startAtLogin)
    }

    func testStartAtLoginAsksForApprovalUntilItIsGiven() {
        let harness = makeHarness()
        harness.service.registerError = LoginItemTestError.boom
        harness.service.stateAfterError = .waitingForApproval
        XCTAssertEqual(harness.actions.setStartAtLogin(true), .needsApproval)
        XCTAssertTrue(harness.settings.startAtLogin)
        harness.service.state = .enabled
        XCTAssertNil(harness.actions.loginItemNotice())
        harness.service.state = .waitingForApproval
        harness.settings.startAtLogin = false
        XCTAssertNil(harness.actions.loginItemNotice())
    }

    func testEveryLoginItemNoticeSaysSomethingElse() {
        let notices: [LoginItemNotice] = [.needsApproval, .couldNotTurnOn, .couldNotTurnOff]
        XCTAssertEqual(Set(notices.map(\.text)).count, notices.count)
    }

    func testSetShowInDockUpdatesSettingsAndNotifies() {
        var captured: Bool?
        let harness = makeHarness(onDock: { captured = $0 })
        harness.actions.setShowInDock(true)
        XCTAssertTrue(harness.settings.showIconInDock)
        XCTAssertEqual(captured, true)
    }
}
