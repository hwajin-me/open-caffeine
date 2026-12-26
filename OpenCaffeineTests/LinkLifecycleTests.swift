@testable import OpenCaffeine
import XCTest

/// Timing and ownership checks that do not open a socket or require a second Mac.
final class LinkLifecycleTests: XCTestCase {
    private final class Link: DeviceLinking {
        var connected: Set<String> = ["a", "b"]
        var sent: [LinkMessage.Kind] = []
        var trafficReads = 0
        var onTraffic: ((UInt64?) -> Void)?

        func peers() -> Set<String> { connected }
        func send(_ data: Data, to peer: String) {
            if let message = LinkMessage(data) { sent.append(message.kind) }
        }
        func traffic(_ completion: @escaping (UInt64?) -> Void) {
            trafficReads += 1
            onTraffic = completion
        }
    }

    private let time = ManualTime()
    private let link = Link()
    private var lastInput: TimeInterval = 0

    private func makeMonitor(_ transport: DeviceLinking) -> LinkedUseMonitor {
        LinkedUseMonitor(
            isEnabled: { true }, ownIdle: { [unowned self] in time.now - lastInput },
            clock: { [time] in time.now }, link: transport, schedule: time.schedule
        )
    }

    func testRealReceiverDoesNotRetainMonitor() {
        let transport = UniversalControlLink()
        var monitor: LinkedUseMonitor? = makeMonitor(transport)
        transport.receiver = monitor
        XCTAssertNotNil(transport.receiver)
        monitor = nil
        XCTAssertNil(transport.receiver)
    }

    func testOverlappingQuestionsRememberInputSinceEachAnswer() {
        let monitor = makeMonitor(link)
        let ask = LinkMessage(kind: .ask, idle: 500).data
        let watch = LinkMessage(kind: .watch, idle: 500).data
        monitor.received(ask, from: "a")
        time.advance(by: 1)
        lastInput = time.now
        time.advance(by: 1)
        monitor.received(ask, from: "b")
        monitor.received(watch, from: "b")
        XCTAssertFalse(link.sent.contains(.used))
        monitor.received(watch, from: "a")
        XCTAssertTrue(link.sent.contains(.used))
    }

    func testPendingTrafficAndTimersDoNotKeepMonitorAlive() {
        var monitor: LinkedUseMonitor? = makeMonitor(link)
        let released = { [weak monitor] in monitor == nil }
        XCTAssertEqual(monitor?.look(delay: 300), .pending)
        time.advance(by: 3)
        XCTAssertNotNil(link.onTraffic)
        monitor?.watchPeers()
        let sent = link.sent.count
        monitor = nil
        XCTAssertTrue(released())
        link.onTraffic?(100)
        time.advance(by: 60)
        XCTAssertEqual(link.sent.count, sent)
        XCTAssertNil(time.nextDelay)
    }

    func testBurstOfLooksCoalescesQuestionsAndTrafficReads() {
        let monitor = makeMonitor(link)
        for _ in 0..<100 { XCTAssertEqual(monitor.look(delay: 300), .pending) }
        time.advance(by: 4)
        XCTAssertEqual(link.sent.count, link.connected.count * LinkedUseMonitor.tries)
        XCTAssertEqual(link.trafficReads, 1)
        link.onTraffic?(1)
        for _ in 0..<100 { XCTAssertEqual(monitor.look(delay: 300), .idle(0)) }
        XCTAssertNil(time.nextDelay)
    }

    func testUnlinkedTrafficDoesNotCarryAcrossReconnection() {
        let monitor = makeMonitor(link)
        XCTAssertEqual(monitor.look(delay: 300), .pending)
        time.advance(by: 3)
        link.onTraffic?(1)
        link.connected = []
        XCTAssertEqual(monitor.look(delay: 300), .idle(0))
        time.advance(by: 301)
        link.connected = ["a", "b"]
        XCTAssertEqual(monitor.look(delay: 300), .pending)
        time.advance(by: 3)
        link.onTraffic?(1)
        XCTAssertEqual(monitor.look(delay: 300), .idle(0))
    }
}
