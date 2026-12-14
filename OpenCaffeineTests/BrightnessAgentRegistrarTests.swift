@testable import OpenCaffeine
import XCTest

final class BrightnessAgentRegistrarTests: XCTestCase {
    private let service = FakeAgentService()
    private let time = ManualTime()
    private var isRestored = true
    private lazy var registrar = BrightnessAgentRegistrar(
        service: service, isRestored: { [unowned self] in isRestored }, schedule: time.schedule
    )

    func testRegisteredExactlyWhileWanted() {
        registrar.sync(wanted: false)
        XCTAssertEqual(service.log, [], "nothing to take away")
        registrar.sync(wanted: true)
        registrar.sync(wanted: true)
        XCTAssertEqual(service.log, ["register"])
        registrar.sync(wanted: false)
        XCTAssertEqual(service.log, ["register", "unregister"])
    }

    /// "Dim Now" while the switch was just turned off and macOS is still unregistering.
    func testWantedAgainWhileUnregisteringIsRegisteredOnceThatIsDone() {
        registrar.sync(wanted: true)
        service.isSlow = true
        registrar.sync(wanted: false)
        registrar.sync(wanted: true)
        XCTAssertEqual(service.log, ["register", "unregister"])
        service.finishUnregistering()
        XCTAssertEqual(service.log, ["register", "unregister", "register"])
        XCTAssertEqual(service.status, .enabled)
    }

    func testUnwantedWhileUnregisteringStaysUnregistered() {
        registrar.sync(wanted: true)
        service.isSlow = true
        registrar.sync(wanted: false)
        service.finishUnregistering()
        XCTAssertEqual(service.log, ["register", "unregister"])
    }

    func testTheUsersChoiceInLoginItemsIsLeftAlone() {
        service.status = .disabledByUser
        registrar.sync(wanted: true)
        registrar.repair()
        XCTAssertEqual(service.log, [])
    }

    func testARefusedRegistrationIsTriedAgainNextTime() {
        service.registerFails = true
        registrar.sync(wanted: true)
        XCTAssertEqual(service.status, .notRegistered)
        service.registerFails = false
        registrar.sync(wanted: true)
        XCTAssertEqual(service.status, .enabled)
    }

    /// Unregistering ends the agent, which is still needed while displays are dark.
    func testStaysRegisteredUntilTheDisplaysAreRestored() {
        registrar.sync(wanted: true)
        isRestored = false
        registrar.sync(wanted: false)
        time.advance(by: 30)
        XCTAssertEqual(service.status, .enabled)
        isRestored = true
        time.advance(by: 1)
        XCTAssertEqual(service.status, .notRegistered)
    }

    func testSwitchingBackOnMeanwhileKeepsIt() {
        registrar.sync(wanted: true)
        isRestored = false
        registrar.sync(wanted: false)
        registrar.sync(wanted: true)
        isRestored = true
        time.advance(by: 200)
        XCTAssertEqual(service.log, ["register"])
    }

    func testAnAbsentMonitorDoesNotKeepItForever() {
        registrar.sync(wanted: true)
        isRestored = false
        registrar.sync(wanted: false)
        time.advance(by: 91)
        XCTAssertEqual(service.status, .notRegistered)
    }

    func testAnUnreachableAgentIsRegisteredAnewOnce() {
        registrar.repair()
        XCTAssertEqual(service.log, [], "not wanted")
        service.status = .enabled
        registrar.sync(wanted: true)
        registrar.repair()
        registrar.repair()
        XCTAssertEqual(service.log, ["register"], "never unregistered on the way")
    }
}

private final class FakeAgentService: AgentRegistering {
    var status = BrightnessAgentStatus.notRegistered
    var registerFails = false
    var onUnregister: () -> Void = {}
    /// macOS takes its time: the status changes only at `finishUnregistering()`.
    var isSlow = false
    private var unregistering: (() -> Void)?
    private(set) var log: [String] = []

    func finishUnregistering() {
        unregistering?()
        unregistering = nil
    }

    func register() throws {
        if registerFails { throw CocoaError(.featureUnsupported) }
        log.append("register")
        status = .enabled
    }

    func unregister(_ completion: @escaping () -> Void) {
        log.append("unregister")
        if isSlow {
            unregistering = { [self] in
                status = .notRegistered
                completion()
            }
            return
        }
        status = .notRegistered
        onUnregister()
        completion()
    }
}
