@testable import OpenCaffeine
import XCTest

/// The app's and the agent's end of the connection, over real XPC inside this process.
final class BrightnessAgentConnectionTests: XCTestCase {
    private let displays = FakeDisplays(["a": 0.8])
    private let journal = FakeJournal()
    private let listener = NSXPCListener.anonymous()
    private let time = ManualTime()
    private var isTrusted = true
    private var exits = 0
    private lazy var core = BrightnessAgentCore(
        journal: journal, control: displays, clock: { [time] in time.now }, schedule: time.schedule
    )
    private lazy var service = BrightnessAgentService(core: core) { [unowned self] _ in isTrusted }
    private lazy var client = makeClient()
    private let entry = DimmedDisplay(id: "a", hardware: "hw-a", level: 0.8)

    override func setUp() {
        core.onIdle = { [unowned self] in exits += 1 }
        listener.delegate = service
        listener.resume()
    }

    override func tearDown() {
        listener.invalidate()
    }

    private func makeClient() -> BrightnessAgentClient {
        BrightnessAgentClient(enabled: { true }, connect: { [listener] in
            NSXPCConnection(listenerEndpoint: listener.endpoint)
        })
    }

    private func arm(
        _ client: BrightnessAgentClient, generation: Int = 1, level: Float = 0.8
    ) -> BrightnessClaim? {
        let entry = DimmedDisplay(id: "a", hardware: "hw-a", level: level)
        let answered = expectation(description: "answer")
        var claim: BrightnessClaim?
        client.arm(owner: "app", generation: generation, displays: [entry]) {
            claim = $0
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
        return claim
    }

    private func renew(generation: Int) -> Bool? {
        let answered = expectation(description: "answer")
        var isHeld: Bool?
        client.renew(owner: "app", generation: generation) {
            isHeld = $0
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
        return isHeld
    }

    private func waitUntil(_ condition: @escaping () -> Bool) {
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 5)
    }

    func testArmRenewAndRelease() {
        XCTAssertTrue(client.isEnabled)
        client.release(owner: "app")  // without a connection: nothing
        XCTAssertEqual(arm(client), .held)
        XCTAssertEqual(journal.stored?.displays, [entry])
        XCTAssertEqual(renew(generation: 1), true)
        XCTAssertEqual(renew(generation: 2), false)
        displays.screens["a"]?.level = 0
        client.release(owner: "app")
        waitUntil { [displays] in displays.level("a") == 0.8 }
        time.advance(by: 5)
        XCTAssertNil(journal.stored)
        waitUntil { [unowned self] in exits == 1 }
    }

    func testASecondAppIsRefused() {
        XCTAssertEqual(arm(client), .held)
        let second = makeClient()
        XCTAssertEqual(arm(second), .refused)
        second.release(owner: "app")
        XCTAssertEqual(renew(generation: 1), true)
        client.release(owner: "app")
    }

    func testTheAgentReactsWhenTheAppDies() {
        var connection: NSXPCConnection?
        let client = BrightnessAgentClient(enabled: { true }, connect: { [listener] in
            connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
            return connection
        })
        XCTAssertEqual(arm(client), .held)
        displays.screens["a"]?.level = 0
        let interrupted = expectation(description: "interrupted")
        client.onLost = interrupted.fulfill
        connection?.interruptionHandler?()  // the agent was killed
        wait(for: [interrupted], timeout: 5)
        let lost = expectation(description: "lost")
        client.onLost = lost.fulfill
        connection?.invalidate()
        wait(for: [lost], timeout: 5)
        waitUntil { [displays] in displays.level("a") == 0.8 }
        XCTAssertEqual(arm(client, generation: 2), .held, "a new connection")
        client.release(owner: "app")
    }

    func testAnUntrustedPeerGetsNowhere() {
        isTrusted = false
        XCTAssertEqual(arm(client), .unreachable)
        XCTAssertNil(journal.stored)
        XCTAssertEqual(renew(generation: 1), false)
    }

    func testABuildWithoutATeamHasNoAgent() {
        let client = BrightnessAgentClient(enabled: { true }, connect: { nil })
        XCTAssertEqual(arm(client), .unreachable)
    }

    func testRecoveringLeavesNothingOpen() {
        journal.stored = BrightnessJournal(owner: "old", displays: [entry])
        displays.screens["a"]?.level = 0
        core.start()
        client.recover()
        waitUntil { [unowned self] in
            time.advance(by: 1)
            return exits == 1
        }
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertNil(journal.stored)
    }

    /// "Dim Now" right after a recovery was asked for, on the same connection: the
    /// recovery's answer must not close it, which would end the new lease.
    func testARecoveryDoesNotEndALeaseTakenMeanwhile() {
        client.recover()
        XCTAssertEqual(arm(client), .held)
        let settled = expectation(description: "the recovery's answer is in")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertEqual(renew(generation: 1), true)
        XCTAssertNotNil(journal.stored)
        client.release(owner: "app")
    }

    func testAGarbledMessageIsRefused() {
        XCTAssertEqual(arm(client, level: .nan), .refused, "there is no JSON for that")
        client.release(owner: "app")
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: BrightnessAgentProtocol.self)
        connection.resume()
        let answered = expectation(description: "answer")
        let agent = connection.remoteObjectProxyWithErrorHandler { _ in } as? BrightnessAgentProtocol
        agent?.arm(owner: "app", generation: 1, displays: Data([1])) {
            XCTAssertFalse($0)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
        connection.invalidate()
    }
}
