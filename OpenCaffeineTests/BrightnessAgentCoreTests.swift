@testable import OpenCaffeine
import XCTest

final class BrightnessAgentCoreTests: XCTestCase {
    private let displays = FakeDisplays(["a": 0.8, "b": 0.4])
    private let journal = FakeJournal()
    private let time = ManualTime()
    private var exits = 0
    private lazy var core = BrightnessAgentCore(
        journal: journal, control: displays, clock: { [time] in time.now }, schedule: time.schedule
    )

    override func setUp() {
        core.onIdle = { [unowned self] in exits += 1 }
        core.connected(1)
    }

    private func entry(_ id: String, _ level: Float) -> DimmedDisplay {
        DimmedDisplay(id: id, hardware: "hw-" + id, level: level)
    }

    private func arm(_ entries: [DimmedDisplay], generation: Int = 1, by connection: Int = 1) -> Bool {
        core.arm(owner: "app \(connection)", generation: generation, displays: entries, by: connection)
    }

    /// Started by launchd at login, with nothing to do.
    func testLeavesWhenThereIsNothingToDo() {
        core.disconnected(1)
        core.start()
        time.advance(by: 3)
        XCTAssertGreaterThan(exits, 0)
        XCTAssertEqual(displays.setCount, 0)
    }

    func testStaysWhileAnAppIsConnected() {
        core.start()
        time.advance(by: 3)
        XCTAssertEqual(exits, 0)
        core.disconnected(1)
        XCTAssertEqual(exits, 1)
    }

    func testTheLeaseRunsFromTheLastRenewal() {
        XCTAssertTrue(arm([entry("a", 0.8)]))
        displays.screens["a"]?.level = 0
        time.advance(by: 9)
        XCTAssertTrue(core.renew(owner: "app 1", generation: 1, by: 1))
        time.advance(by: 9.5)
        XCTAssertEqual(displays.level("a"), 0)
        time.advance(by: 1)
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertFalse(core.renew(owner: "app 1", generation: 1, by: 1), "the app learns of it")
    }

    func testOnlyTheHolderRenewsAndReleases() {
        XCTAssertTrue(arm([entry("a", 0.8)], generation: 4))
        displays.screens["a"]?.level = 0
        XCTAssertFalse(core.renew(owner: "app 1", generation: 3, by: 1))
        XCTAssertFalse(core.renew(owner: "app 2", generation: 4, by: 1))
        XCTAssertFalse(core.renew(owner: "app 1", generation: 4, by: 2))
        core.release(owner: "app 1", by: 2)
        core.release(owner: "app 2", by: 1)
        core.disconnected(2)
        XCTAssertEqual(displays.level("a"), 0)
        core.release(owner: "app 1", by: 1)
        XCTAssertEqual(displays.level("a"), 0.8)
    }

    /// The relaunched app sees a dark display and takes 0 for its level, or has none of it.
    func testANewClaimNeverLosesAnOriginal() {
        journal.stored = BrightnessJournal(owner: "old", displays: [entry("a", 0.8), entry("b", 0.4), entry("c", 1)])
        displays.screens["a"]?.level = 0
        XCTAssertTrue(arm([entry("a", 0.05), entry("b", 0.6)]))
        XCTAssertEqual(journal.stored?.displays, [entry("a", 0.8), entry("b", 0.6), entry("c", 1)])
    }

    func testADisplayThatCannotBeReadKeepsWhatTheAppSays() {
        journal.stored = BrightnessJournal(owner: "old", displays: [entry("a", 0.8)])
        displays.screens["a"]?.isOnline = false
        XCTAssertTrue(arm([entry("a", 0.5)]))
        XCTAssertEqual(journal.stored?.displays, [entry("a", 0.5)])
    }

    func testWithoutAJournalThereIsNoLease() {
        journal.saveFails = true
        XCTAssertFalse(arm([entry("a", 0.8)]))
        XCTAssertFalse(core.renew(owner: "app 1", generation: 1, by: 1))
        journal.saveFails = false
        XCTAssertTrue(arm([entry("a", 0.8)]))
        journal.saveFails = true
        displays.screens["a"]?.level = 0
        XCTAssertFalse(arm([entry("a", 0.8), entry("b", 0.4)], generation: 2), "the first claim still stands")
        XCTAssertTrue(core.renew(owner: "app 1", generation: 1, by: 1))
        XCTAssertEqual(displays.level("a"), 0)
    }

    func testAMonitorThatIsBackIsRestoredWhileTheAgentRuns() {
        journal.stored = BrightnessJournal(owner: "old", displays: [entry("b", 0.4)])
        displays.screens["b"]?.level = 0
        displays.screens["b"]?.isOnline = false
        core.start()
        core.displaysDidChange()
        XCTAssertEqual(displays.setCount, 0, "first gives an app the time to claim them")
        time.advance(by: 100)
        displays.screens["b"]?.isOnline = true
        core.displaysDidChange()
        XCTAssertEqual(displays.level("b"), 0.4)
        XCTAssertTrue(arm([entry("a", 0.8)]))
        displays.screens["b"]?.level = 0
        core.displaysDidChange()
        XCTAssertEqual(displays.level("b"), 0, "dark on purpose")
    }

    func testSecondConnectionRechecksTheFirstMonitorBeforeClearingJournal() {
        core.start()
        time.advance(by: 10)
        journal.stored = BrightnessJournal(owner: "old", displays: [entry("a", 0.8), entry("b", 0.4)])
        displays.screens["a"]?.level = 0
        displays.screens["b"]?.level = 0
        displays.screens["b"]?.isOnline = false
        core.displaysDidChange()
        time.advance(by: 2.9)
        XCTAssertEqual(displays.level("a"), 0.8)
        displays.screens["a"]?.level = 0
        displays.screens["b"]?.isOnline = true
        core.displaysDidChange()
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(displays.level("b"), 0.4)
        time.advance(by: 4)
        XCTAssertNil(journal.stored)
    }

    func testAnUnreadableJournalIsNotWrittenOver() {
        journal.stored = BrightnessJournal(owner: "old", displays: [entry("away", 0.7)])
        journal.isUnreadable = true
        XCTAssertFalse(arm([entry("a", 0.8)]))
        XCTAssertEqual(journal.stored?.displays, [entry("away", 0.7)])
        journal.isUnreadable = false
        XCTAssertTrue(arm([entry("a", 0.8)]))
        XCTAssertEqual(Set(journal.stored?.displays.map(\.id) ?? []), ["a", "away"])
    }

    // MARK: Being stopped

    func testRestoresBeforeItGoes() {
        journal.stored = BrightnessJournal(owner: "old", displays: [entry("a", 0.8)])
        displays.screens["a"]?.level = 0
        var result: Bool?
        core.terminate { result = $0 }
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertNil(result)
        XCTAssertFalse(arm([entry("a", 0.8)]), "takes nothing on any more")
        time.advance(by: 0.3)
        XCTAssertEqual(result, true)
        XCTAssertEqual(exits, 0)
    }

    /// The app may have its claim's answer still to act on, and darken after this is gone:
    /// the journal stays for whoever starts next, and launchd is asked to start it again.
    func testStoppedDuringALeaseRestoresButKeepsTheJournal() {
        XCTAssertTrue(arm([entry("a", 0.8)]))
        displays.screens["a"]?.level = 0
        var result: Bool?
        core.terminate { result = $0 }
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(result, false)
        core.displaysDidChange()  // a late notification must not start a pass that drops the journal
        time.advance(by: 5)
        XCTAssertEqual(journal.stored?.displays, [entry("a", 0.8)])
        XCTAssertFalse(arm([entry("a", 0.8)]), "takes nothing on any more")
    }

    /// Started again after it died: the app may still act on what the old one answered.
    func testStoppedDuringALeaseWithTheJournalGoneMeanwhile() {
        XCTAssertTrue(arm([entry("a", 0.8)]))
        journal.stored = nil
        var result: Bool?
        core.terminate { result = $0 }
        XCTAssertEqual(result, false)
    }

    func testStoppedWhileJustStartedKeepsTheJournal() {
        journal.stored = BrightnessJournal(owner: "app", displays: [entry("a", 0.8)])
        core.start()
        var result: Bool?
        core.terminate { result = $0 }
        XCTAssertEqual(result, false)
        time.advance(by: 5)
        XCTAssertEqual(journal.stored?.displays, [entry("a", 0.8)])
    }

    func testReportsADisplayThatStayedDark() {
        XCTAssertTrue(arm([entry("a", 0.8)]))
        displays.screens["a"]?.level = 0
        displays.screens["a"]?.isStuck = true
        var result: Bool?
        core.terminate { result = $0 }
        time.advance(by: 0.3)
        XCTAssertEqual(result, false)
        XCTAssertNotNil(journal.stored)
    }

    func testStoppedWithNothingDark() {
        var result: Bool?
        core.terminate { result = $0 }
        XCTAssertEqual(result, true)
    }
}
