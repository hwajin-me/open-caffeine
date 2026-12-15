@testable import OpenCaffeine
import XCTest

final class BrightnessDimmerTests: XCTestCase {
    private let time = ManualTime()
    private let log = DimmingLog()
    private lazy var journal = FakeJournal(log: log)
    private var guardian: FakeGuardian!

    private func makeDimmer(
        _ displays: FakeDisplays, owner: String = "app", setUp: (FakeGuardian) -> Void = { _ in }
    ) -> BrightnessDimmer {
        guardian = FakeGuardian(displays, journal: journal, time: time)
        setUp(guardian)
        return BrightnessDimmer(
            control: displays, journal: journal, guardian: guardian, owner: owner, clock: { [time] in time.now },
            schedule: time.schedule
        )
    }

    func testTheOriginalIsSafeBeforeAnyDisplayIsTouched() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4], log: log)
        makeDimmer(displays).darken()
        XCTAssertEqual(log.events, ["save 2", "set a 0.0", "set b 0.0"])
        XCTAssertEqual(journal.stored?.owner, "app")
        XCTAssertEqual(journal.stored?.displays.map(\.level), [0.8, 0.4])
    }

    func testADisplayAnotherAppBringsBackUpGoesDarkOnceMore() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["b"]?.level = 0.01  // brightness sync fading it back in
        time.advance(by: BrightnessDimmer.darkCheck)
        XCTAssertEqual(displays.level("a"), 0)
        XCTAssertEqual(displays.level("b"), 0)
        displays.screens["b"]?.level = 0.3  // later changes are somebody's choice
        time.advance(by: 30)
        XCTAssertEqual(displays.level("b"), 0.3)
        XCTAssertFalse(dimmer.isBright)
    }

    func testIsBrightIgnoresDisplaysThatAreAwayOrUnreadable() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        displays.screens["a"]?.level = 0.1
        XCTAssertFalse(dimmer.isBright)
        displays.screens["a"]?.isOnline = false
        displays.screens["b"]?.isReadable = false
        XCTAssertTrue(dimmer.isBright)
    }

    func testDisplayChangesWhileRestoringLeaveTheLeaseToItsRelease() {
        let displays = FakeDisplays(["a": 0.8], log: log)
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        dimmer.restoreLeftovers()
        XCTAssertNotNil(journal.stored, "not recovered early")
        time.advance(by: 3)
        XCTAssertNil(journal.stored)
    }

    func testTheAgentIsReleasedOnlyAfterTheAppHasRestored() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4], log: log)
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        XCTAssertNotNil(guardian.core, "still holding the lease while the app restores")
        time.advance(by: 3)
        XCTAssertEqual(log.events.filter { $0.hasPrefix("set") && !$0.hasSuffix(" 0.0") }, ["set a 0.8", "set b 0.4"])
        XCTAssertNil(journal.stored)
    }

    func testRestoresEveryLevelThenForgetsThem() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(displays.level("b"), 0.4)
        XCTAssertNotNil(journal.stored)
        time.advance(by: 3)
        XCTAssertNil(journal.stored)
        XCTAssertNil(guardian.core, "nothing left to do, so the agent is gone")
        time.advance(by: 100)
        XCTAssertNil(time.nextDelay)
    }

    func testWithoutAGuardOrAJournalNoDisplayIsTouched() {
        let displays = FakeDisplays(["a": 0.8])
        makeDimmer(displays) { $0.isEnabled = false }.darken()
        XCTAssertNil(guardian.core)
        var reports = 0
        let dimmer = makeDimmer(displays) { $0.isUnreachable = true }
        dimmer.onUnreachable = { reports += 1 }
        dimmer.darken()
        XCTAssertEqual(reports, 1)
        journal.saveFails = true
        makeDimmer(displays).darken()
        XCTAssertEqual(displays.setCount, 0)
        time.advance(by: 100)
        XCTAssertNil(guardian.core)
    }

    func testADisplayThatIsDarkOrUnreadableIsLeftAlone() {
        let displays = FakeDisplays(["dark": 0.01, "odd": 0.5])
        displays.screens["odd"]?.isReadable = false
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        XCTAssertEqual(displays.setCount, 0)
        XCTAssertNil(journal.stored)
    }

    // MARK: Other apps and the brightness keys

    func testNeverDarkensADisplayAgainThatSomeoneBrightened() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.level = 0.5
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0.5)
        dimmer.restore()
        time.advance(by: 100)
        XCTAssertEqual(displays.level("a"), 0.5)
        XCTAssertEqual(displays.setCount, 1)
        XCTAssertNil(journal.stored)
    }

    func testABrightnessKeyThatActsAfterTheRestoreDoesNotLeaveItDark() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        time.advance(by: 0.3)
        displays.screens["a"]?.level = 1 / 16
        time.advance(by: 1)
        XCTAssertEqual(displays.level("a"), 0.8)
        time.advance(by: 3)
        XCTAssertNil(journal.stored)
    }

    // MARK: Failures

    func testARestoreThatDoesNotWorkIsRetriedForAMinuteAndThenWhenThingsChange() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.isStuck = true
        dimmer.restore()
        time.advance(by: 120)
        XCTAssertEqual(displays.setCount, 1 + 8 + 8, "the app and the agent")
        XCTAssertNil(time.nextDelay)
        XCTAssertEqual(journal.stored?.displays.first?.level, 0.8)

        displays.screens["a"]?.isStuck = false
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.8)
    }

    func testDarkeningAgainKeepsTheOriginalOfADisplayThatIsStillDark() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.isStuck = true
        dimmer.restore()
        dimmer.darken()
        XCTAssertEqual(journal.stored?.displays.map(\.level), [0.8])
        guardian.kill()  // neither does losing the guard forget it
        dimmer.restore()
        dimmer.darken()
        displays.screens["a"]?.isStuck = false
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.8)
    }

    func testDarkeningAgainRightAfterTheRestoreTakesTheNewLevel() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        displays.screens["a"]?.level = 0.6
        dimmer.darken()
        XCTAssertEqual(journal.stored?.displays.map(\.level), [0.6])
    }

    func testAnAnswerToAnEarlierClaimDarkensNothing() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays) { $0.repliesLate = true }
        dimmer.darken()
        dimmer.restore()
        dimmer.darken()
        guardian.deliverReply()
        XCTAssertEqual(displays.level("a"), 0.8)
        guardian.deliverReply()
        XCTAssertEqual(displays.level("a"), 0)
    }

    // MARK: Connecting and disconnecting

    func testANewDisplayIsDarkenedTooAndAnAbsentOneGetsItsLevelWhenItReturns() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4])
        displays.screens["b"]?.isOnline = false
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["b"]?.isOnline = true
        dimmer.darken()
        XCTAssertEqual(displays.level("b"), 0)

        displays.screens["a"]?.isOnline = false
        dimmer.restore()
        time.advance(by: 120)
        XCTAssertEqual(displays.level("b"), 0.4)
        XCTAssertEqual(journal.stored?.displays.map(\.id), ["a"])

        displays.screens["a"]?.isOnline = true
        dimmer.restoreLeftovers()
        XCTAssertEqual(displays.level("a"), 0.8)
        time.advance(by: 10)
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertNil(journal.stored)
    }

    func testADisplayReconnectedWhileDarkIsDarkenedAgain() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.isOnline = false
        dimmer.darken()
        displays.screens["a"]?.isOnline = true
        displays.screens["a"]?.level = 0.7  // macOS gave it a level when it came back
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0)
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.8)  // the level it had before the dimming
    }

    // MARK: Quitting and crashing

    func testQuittingRestoresAndLeavesTheCheckToTheGuard() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.appWillTerminate()
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertNotNil(journal.stored)
        guardian.appIsGone()
        time.advance(by: 4)
        XCTAssertNil(journal.stored)
        XCTAssertNil(guardian.core)
    }

    func testALaunchWithNothingLeftDoesNothing() {
        makeDimmer(FakeDisplays(["a": 0])).restoreLeftovers()
        XCTAssertTrue(log.events.isEmpty)
    }
}

extension BrightnessDimmerTests {
    /// Dimmed again while the levels come back, and that claim is refused: the displays
    /// still on their way back keep the lease.
    func testARefusedClaimDuringARestoreKeepsTheLease() {
        let displays = FakeDisplays(["a": 0.8], log: log)
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        let exits = guardian.exits
        journal.isUnreadable = true
        dimmer.darken()
        time.advance(by: 0.5)
        XCTAssertNotNil(guardian.core)
        XCTAssertEqual(guardian.exits, exits)
    }

    func testARefusedClaimForANewDisplayKeepsTheLeaseWhileTheDarkOnesComeBack() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4], log: log)
        displays.screens["b"]?.isOnline = false
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0)
        let exits = guardian.exits
        journal.isUnreadable = true  // the agent refuses the next claim
        displays.screens["b"]?.isOnline = true
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0.8, "given back at once")
        XCTAssertEqual(displays.level("b"), 0.4, "never touched")
        time.advance(by: 0.5)
        XCTAssertNotNil(guardian.core, "still holding the lease while a comes back")
        XCTAssertEqual(guardian.exits, exits)
    }

    /// The guard's first start after an update takes longer than the app waits.
    func testAnUnansweredClaimIsMadeAgainOnceTheGuardIsUp() {
        let displays = FakeDisplays(["a": 0.8], log: log)
        let dimmer = makeDimmer(displays)
        guardian.isUnreachable = true
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0.8, "not without the guard")
        guardian.isUnreachable = false
        time.advance(by: BrightnessDimmer.claimRetry)
        XCTAssertEqual(displays.level("a"), 0)
        dimmer.restore()
        time.advance(by: 3)
        XCTAssertEqual(displays.level("a"), 0.8)
    }

    func testAGuardThatNeverAnswersIsGivenUpOn() {
        let displays = FakeDisplays(["a": 0.8], log: log)
        let dimmer = makeDimmer(displays)
        var unreachable = 0
        dimmer.onUnreachable = { unreachable += 1 }
        guardian.isUnreachable = true
        dimmer.darken()
        time.advance(by: 60)
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(unreachable, 6, "five more tries, then no more")
        XCTAssertNil(time.nextDelay, "nothing left to do")
    }

    /// The answer to the claim that timed out arrives while the app waits to ask again.
    func testALateAnswerToATimedOutClaimIsIgnored() {
        let displays = FakeDisplays(["a": 0.8], log: log)
        let dimmer = makeDimmer(displays)
        guardian.repliesLate = true
        dimmer.darken()
        time.advance(by: BrightnessDimmer.answerTime)
        guardian.repliesLate = false
        guardian.deliverReply()
        XCTAssertEqual(displays.level("a"), 0.8)
        time.advance(by: BrightnessDimmer.claimRetry)
        XCTAssertEqual(displays.level("a"), 0, "the retry's own answer darkens it")
    }

    /// The guard says yes, but only after its lease may have run out again: nothing is
    /// darkened on that, and the displays are claimed again.
    func testAHeldAnswerThatComesTooLateIsNotTrusted() {
        let displays = FakeDisplays(["a": 0.8], log: log)
        let dimmer = makeDimmer(displays)
        guardian.repliesLate = true
        dimmer.darken()
        time.advance(by: BrightnessDimmer.freshFor + 0.1)
        guardian.deliverReply()
        XCTAssertEqual(displays.level("a"), 0.8)
        guardian.deliverReply()
        XCTAssertEqual(displays.level("a"), 0, "the new claim, answered at once, darkens it")
    }

    /// A guard that keeps falling over while it starts: the lost connections cost no tries
    /// of their own, so the claims that time out are still made again until one is held.
    func testLostConnectionsBeforeAnyLeaseDontUseUpTheTries() {
        let displays = FakeDisplays(["a": 0.8], log: log)
        let dimmer = makeDimmer(displays)
        guardian.repliesLate = true
        dimmer.darken()
        for _ in 0..<6 { guardian.kill() }
        guardian.repliesLate = false
        time.advance(by: BrightnessDimmer.answerTime + BrightnessDimmer.claimRetry + 2)
        XCTAssertEqual(displays.level("a"), 0)
    }
}
