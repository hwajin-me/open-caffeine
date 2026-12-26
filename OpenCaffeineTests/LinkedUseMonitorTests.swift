@testable import OpenCaffeine
import XCTest

/// Two Macs linked by Universal Control, each with its own dimmer and monitor.
final class LinkedUseMonitorTests: XCTestCase {
    private let time = ManualTime()
    private lazy var here = LinkedMac("here", time: time)
    private lazy var there = LinkedMac("there", time: time)

    private func link() {
        here.connect(to: there)
        there.connect(to: here)
    }

    private func start(_ macs: LinkedMac...) { macs.forEach { $0.dimmer.refresh() } }

    func testBothDimOnceBothAreIdle() {
        link()
        start(here, there)
        time.advance(by: 200)
        there.use()
        time.advance(by: 290)
        XCTAssertFalse(here.dimmer.isDimmed, "the other one was used 290 s ago")
        time.advance(by: 15)
        XCTAssertTrue(here.dimmer.isDimmed)
        XCTAssertTrue(there.dimmer.isDimmed)
    }

    func testUsingOneLightsBoth() {
        link()
        start(here, there)
        time.advance(by: 310)
        XCTAssertTrue(here.dimmer.isDimmed)
        there.use()
        time.advance(by: 2)
        XCTAssertFalse(there.dimmer.isDimmed)
        XCTAssertFalse(here.dimmer.isDimmed)
        time.advance(by: 310)
        XCTAssertTrue(here.dimmer.isDimmed, "and both dim again")
        XCTAssertTrue(there.dimmer.isDimmed)
    }

    /// Its displays aren't dimmed, so only the request to watch tells it to report use.
    func testAMacThatDoesNotDimStillReportsUse() {
        link()
        start(here)
        time.advance(by: 310)
        XCTAssertTrue(here.dimmer.isDimmed)
        time.advance(by: 5000)
        XCTAssertTrue(here.dimmer.isDimmed)
        let sent = here.sent + there.sent
        time.advance(by: 5000)
        XCTAssertEqual(here.sent + there.sent, sent, "nothing is sent while both are idle")
        there.use()
        time.advance(by: 2)
        XCTAssertFalse(here.dimmer.isDimmed)
    }

    func testLostMessagesAreSentAgain() {
        link()
        here.losing = 2
        start(here)
        time.advance(by: 303)
        XCTAssertTrue(here.dimmer.isDimmed)
        there.losing = 2
        there.use()
        time.advance(by: 4)
        XCTAssertFalse(here.dimmer.isDimmed)
    }

    /// Used after it answered "idle", before the displays here went dark.
    func testUseJustBeforeDimmingIsNotMissed() {
        link()
        start(here)
        time.advance(by: 300.5)
        XCTAssertFalse(here.dimmer.isDimmed)
        there.use()
        time.advance(by: 3)
        XCTAssertFalse(here.dimmer.isDimmed)
    }

    func testDimNowIgnoresTheOtherMac() {
        link()
        start(here)
        time.advance(by: 310)
        here.use()
        time.advance(by: 1)
        here.dimmer.dimNow()
        there.use()
        time.advance(by: 5)
        XCTAssertTrue(here.dimmer.isDimmed)
    }

    func testAShutLidIgnoresTheOtherMac() {
        link()
        start(here)
        here.dimmer.shutLidChanged(to: .keptUnlocked)
        time.advance(by: 1)
        here.use()
        time.advance(by: 1)
        XCTAssertFalse(here.dimmer.isDimmed)
        there.use()
        time.advance(by: DisplayDimmer.shutLidDelay)
        XCTAssertTrue(here.dimmer.isDimmed)
        XCTAssertEqual(here.sent, 0)
    }

    func testSwitchedOffTheOtherMacDoesNotCount() {
        link()
        here.isEnabled = false
        start(here)
        time.advance(by: 299)
        there.use()
        time.advance(by: 2)
        XCTAssertTrue(here.dimmer.isDimmed)
        there.use()
        time.advance(by: 5)
        XCTAssertTrue(here.dimmer.isDimmed)
        XCTAssertEqual(here.sent, 0)
    }

    func testAnUnlinkedMacIsNotDelayed() {
        start(here)
        time.advance(by: 301)
        XCTAssertTrue(here.dimmer.isDimmed)
    }

}

extension LinkedUseMonitorTests {
    func testNewDeviceCannotInheritAnIdleAnswer() {
        link()
        time.advance(by: 301)
        XCTAssertEqual(here.monitor.look(delay: 300), .pending)
        time.advance(by: 0.2)
        here.silentDevice = "iPad"
        XCTAssertEqual(here.monitor.look(delay: 300), .pending)
        time.advance(by: 2.5)
        XCTAssertEqual(here.trafficReads, 1)
    }

    func testChangedPeersInvalidatePendingTraffic() {
        here.silentDevice = "iPad"
        here.holdsTraffic = true
        XCTAssertEqual(here.monitor.look(delay: 300), .pending)
        time.advance(by: 3)
        here.silentDevice = "another iPad"
        XCTAssertEqual(here.monitor.look(delay: 300), .pending)
        here.heldTraffic?(42)
        XCTAssertEqual(here.monitor.look(delay: 300), .pending)
        time.advance(by: 3)
        XCTAssertEqual(here.trafficReads, 2)
    }

    func testWatchStopsAfterRequestingMacDisconnects() {
        link()
        here.monitor.watchPeers()
        time.advance(by: 3)
        XCTAssertGreaterThan(there.inputReads, 0)
        there.disconnect()
        there.silentDevice = "iPad"
        time.advance(by: 65)
        let reads = there.inputReads
        time.advance(by: 60)
        XCTAssertEqual(there.inputReads, reads)
        XCTAssertNil(time.nextDelay)
    }

    func testWatchingWithoutPeersSchedulesNothing() {
        here.monitor.watchPeers()
        XCTAssertNil(time.nextDelay)
        XCTAssertEqual(here.inputReads, 0)
    }

    func testOneInputSnapshotPerBroadcast() {
        link()
        here.silentDevice = "iPad"
        here.monitor.watchPeers()
        XCTAssertEqual(here.sent, 2)
        XCTAssertEqual(here.inputReads, 1)
    }

    func testTheEndOfALinkCountsAsUse() {
        link()
        start(here)
        time.advance(by: 200)
        there.use()
        time.advance(by: 150)
        here.disconnect()
        time.advance(by: 160)  // looks at 500 s and finds no link
        XCTAssertFalse(here.dimmer.isDimmed)
        time.advance(by: 300)
        XCTAssertTrue(here.dimmer.isDimmed)
    }

    func testALinkThatEndedLongAgoDoesNotDelayDimming() {
        link()
        start(here)
        time.advance(by: 310)
        XCTAssertTrue(here.dimmer.isDimmed)
        here.disconnect()
        time.advance(by: 5000)
        here.use()
        time.advance(by: 302)
        XCTAssertTrue(here.dimmer.isDimmed)
    }

    /// Another device keeps the question open for seconds after this one's answer.
    func testUseWhileAnotherDeviceIsStillAskedIsReported() {
        link()
        start(here)
        here.silentDevice = "iPad"
        here.holdsTraffic = true
        time.advance(by: 700)
        here.heldTraffic?(7)
        time.advance(by: 302.5)  // the second reading decides
        there.use()
        time.advance(by: 5)
        XCTAssertFalse(here.dimmer.isDimmed)
        here.heldTraffic?(7)
        time.advance(by: 4)
        XCTAssertFalse(here.dimmer.isDimmed)
    }

    func testALinkThatEndsWhileAskingDoesNotLeaveTheQuestionOpen() {
        link()
        there.isEnabled = false
        start(here)
        time.advance(by: 300.5)
        here.disconnect()
        time.advance(by: 305)
        XCTAssertTrue(here.dimmer.isDimmed)
    }

    // MARK: A device that doesn't answer

    func testWithoutAnAnswerTrafficCountsAsUse() {
        link()
        there.isEnabled = false
        here.traffic = 100
        start(here)
        time.advance(by: 400)
        XCTAssertFalse(here.dimmer.isDimmed, "nothing to compare the first reading with")
        here.traffic = 200
        time.advance(by: 300)
        XCTAssertFalse(here.dimmer.isDimmed)
        time.advance(by: 320)
        XCTAssertTrue(here.dimmer.isDimmed)
    }

    func testAnUnreadableTrafficKeepsTheDisplaysLit() {
        link()
        there.isEnabled = false
        here.traffic = nil
        start(here)
        time.advance(by: 3000)
        XCTAssertFalse(here.dimmer.isDimmed)
    }

    func testATrafficReadingThatComesAfterSwitchingOffIsIgnored() {
        link()
        there.isEnabled = false
        here.holdsTraffic = true
        start(here)
        time.advance(by: 303)
        XCTAssertEqual(here.monitor.look(delay: 300), .pending)
        here.isEnabled = false
        here.monitor.reset()
        here.heldTraffic?(5)
        XCTAssertEqual(here.monitor.look(delay: 300), .notLinked)
    }

    // MARK: Messages

    func testMessagesSurviveTheTrip() {
        for kind in [LinkMessage.Kind.ask, .answer, .watch, .used] {
            let message = LinkMessage(kind: kind, idle: 70_123.5)
            XCTAssertEqual(LinkMessage(message.data), message)
        }
        XCTAssertEqual(LinkMessage(LinkMessage(kind: .ask, idle: -3).data)?.idle, 0)
        XCTAssertEqual(LinkMessage(LinkMessage(kind: .ask, idle: .nan).data)?.idle, 0)
        XCTAssertEqual(LinkMessage(LinkMessage(kind: .ask, idle: .infinity).data)?.idle, 4_294_967.295)
    }

    func testOtherDataIsNoMessage() {
        var data = LinkMessage(kind: .ask, idle: 1).data
        XCTAssertNil(LinkMessage(data.dropLast()))
        XCTAssertNil(LinkMessage(Data()))
        data[5] = 9
        XCTAssertNil(LinkMessage(data))
        data[5] = 0
        data[4] = 2
        XCTAssertNil(LinkMessage(data), "another version")
    }

    func testAStrangerIsNotAnswered() {
        link()
        here.monitor.received(LinkMessage(kind: .ask, idle: 0).data, from: "stranger")
        XCTAssertEqual(here.sent, 0)
    }
}

private final class LinkedMac {
    // The simulated computer owns the monitor. Its link must not retain the computer.
    private final class Link: DeviceLinking {
        unowned let mac: LinkedMac
        init(_ mac: LinkedMac) { self.mac = mac }
        func peers() -> Set<String> { mac.peers() }
        func send(_ data: Data, to peer: String) { mac.send(data, to: peer) }
        func traffic(_ completion: @escaping (UInt64?) -> Void) { mac.traffic(completion) }
    }

    let name: String
    let time: ManualTime
    var isEnabled = true
    var traffic: UInt64? = 0
    var holdsTraffic = false
    var silentDevice: String?
    var heldTraffic: ((UInt64?) -> Void)?
    /// How many of the next messages get lost.
    var losing = 0
    private(set) var sent = 0
    private(set) var inputReads = 0
    private(set) var trafficReads = 0
    private var lastInput: TimeInterval
    private weak var other: LinkedMac?
    private let displays = FakeDisplays(["a": 0.8])
    private let journal = FakeJournal()

    lazy var monitor = LinkedUseMonitor(
        isEnabled: { [unowned self] in isEnabled },
        ownIdle: { [unowned self] in
            inputReads += 1
            return time.now - lastInput
        },
        clock: { [time] in time.now },
        link: Link(self),
        schedule: time.schedule
    )
    lazy var dimmer: DisplayDimmer = {
        let dimmer = DisplayDimmer(
            conditions: { DimConditions(enabled: true, sessionActive: true, delay: 300) },
            idleTime: { [unowned self] in
                IdleTime(hardware: time.now - lastInput, session: time.now - lastInput)
            },
            clock: { [time] in time.now },
            cover: FakeCover(),
            brightness: BrightnessDimmer(
                control: displays, journal: journal,
                guardian: FakeGuardian(displays, journal: journal, time: time),
                clock: { [time] in time.now }, schedule: time.schedule
            ),
            assertion: MockSleepAssertion(),
            schedule: time.schedule,
            linkedUse: { [unowned self] in monitor.look(delay: $0) }
        )
        dimmer.onDimmedWhenIdle = { [unowned self] in monitor.watchPeers() }
        monitor.onUse = { [weak dimmer] in dimmer?.linkedDeviceUsed() }
        return dimmer
    }()

    init(_ name: String, time: ManualTime) {
        self.name = name
        self.time = time
        lastInput = time.now
    }

    func connect(to other: LinkedMac) { self.other = other }
    func disconnect() { other = nil }
    func use() { lastInput = time.now }

    func peers() -> Set<String> { Set([other?.name, silentDevice].compactMap { $0 }) }

    func send(_ data: Data, to peer: String) {
        sent += 1
        guard peer != silentDevice else { return }
        guard losing == 0 else { return losing -= 1 }
        time.schedule(0.02) { [weak other, name] in other?.monitor.received(data, from: name) }
    }

    func traffic(_ completion: @escaping (UInt64?) -> Void) {
        trafficReads += 1
        if holdsTraffic { heldTraffic = completion } else { completion(traffic) }
    }
}
