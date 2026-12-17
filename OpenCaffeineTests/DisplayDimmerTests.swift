@testable import OpenCaffeine
import XCTest

final class DisplayDimmerTests: XCTestCase {
    let time = ManualTime()
    let displays = FakeDisplays(["a": 0.8, "b": 0.4])
    let cover = FakeCover()
    let journal = FakeJournal()
    lazy var guardian = FakeGuardian(displays, journal: journal, time: time)
    let assertion = MockSleepAssertion()
    var conditions = DimConditions(enabled: true, sessionActive: true, delay: 300)
    /// When somebody last used the Mac, here or from elsewhere.
    var lastInput: TimeInterval = 1000
    var lastRemoteInput: TimeInterval = 0

    lazy var dimmer = DisplayDimmer(
        conditions: { [unowned self] in conditions },
        idleTime: { [unowned self] in
            IdleTime(hardware: time.now - lastInput, session: time.now - max(lastInput, lastRemoteInput))
        },
        clock: { [unowned self] in time.now },
        cover: cover,
        brightness: BrightnessDimmer(
            control: displays, journal: journal, guardian: guardian,
            clock: { [time] in time.now }, schedule: time.schedule
        ),
        assertion: assertion,
        schedule: time.schedule
    )

    func startAndDim() {
        dimmer.refresh()
        time.advance(by: 300)
        assertDark()
    }

    func assertDark(line: UInt = #line) {
        XCTAssertTrue(dimmer.isDimmed, line: line)
        XCTAssertEqual(displays.level("a"), 0, line: line)
        XCTAssertEqual(displays.level("b"), 0, line: line)
        XCTAssertTrue(assertion.isActive, line: line)
    }

    func assertLit(line: UInt = #line) {
        XCTAssertFalse(dimmer.isDimmed, line: line)
        XCTAssertEqual(displays.level("a"), 0.8, line: line)
        XCTAssertEqual(displays.level("b"), 0.4, line: line)
        XCTAssertFalse(cover.isShown, line: line)
        XCTAssertFalse(assertion.isActive, line: line)
    }


    // MARK: A shut lid kept unlocked

    /// The display stays on (turning it off would lock the Mac) and goes dark at once,
    /// even with dimming switched off; opening the lid lights it.
    func testAShutLidKeptUnlockedIsDarkUntilTheLidOpens() {
        conditions.enabled = false
        dimmer.refresh()
        dimmer.shutLidChanged(to: .keptUnlocked)
        time.advance(by: 1)
        assertDark()
        time.advance(by: 3600)
        assertDark()
        dimmer.shutLidChanged(to: .notAlone)
        time.advance(by: 2)
        assertLit()
    }

    /// A key on an external keyboard lights it; nobody can see it, so it is dark again soon.
    func testAShutLidKeptUnlockedGoesDarkAgainAfterInput() {
        dimmer.shutLidChanged(to: .keptUnlocked)
        time.advance(by: 1)
        lastInput = time.now
        time.advance(by: 1)
        XCTAssertFalse(dimmer.isDimmed)
        time.advance(by: DisplayDimmer.shutLidDelay + 1)
        assertDark()
    }

    /// Turned off: nothing to dim, and no assertion to keep it lit.
    func testAShutLidTurnedOffIsNotDimmed() {
        startAndDim()
        dimmer.shutLidChanged(to: .displayOff)
        time.advance(by: 2)
        assertLit()
        dimmer.shutLidChanged(to: .notAlone)
        XCTAssertFalse(dimmer.isDimmed)
    }

    // MARK: Going dark

    func testWaitsForExactlyTheRestOfTheDelay() {
        dimmer.refresh()
        XCTAssertEqual(time.nextDelay, 300)
        time.advance(by: 100)
        lastInput = time.now
        time.advance(by: 200)
        assertLit()
        XCTAssertEqual(time.nextDelay, 100)
        time.advance(by: 100)
        assertDark()
        XCTAssertTrue(cover.isShown)
    }

    func testTimeBeforeTheSessionDoesNotCount() {
        conditions.sessionActive = false
        dimmer.refresh()
        time.advance(by: 1000)
        assertLit()
        XCTAssertNil(time.nextDelay)
        conditions.sessionActive = true
        dimmer.refresh()
        time.advance(by: 299)
        assertLit()
        time.advance(by: 1)
        assertDark()
    }

    func testSwitchedOffItDoesNothing() {
        conditions.enabled = false
        dimmer.refresh()
        time.advance(by: 1000)
        assertLit()
        XCTAssertEqual(displays.setCount, 0)
    }

    func testAShorterDelayAppliesRightAway() {
        dimmer.refresh()
        time.advance(by: 100)
        conditions.delay = 60
        dimmer.refresh()
        assertDark()
    }

    func testStaysLitWhenTheDisplayAssertionFailsAndTriesAgain() {
        assertion.acquireError = SleepAssertionError.ioReturnFailure(1)
        dimmer.refresh()
        time.advance(by: 300)
        assertLit()
        assertion.acquireError = nil
        time.advance(by: 60)
        assertDark()
    }

    // MARK: Lighting up

    func testInputLightsTheDisplaysWithinATenthOfASecondAndStartsOver() {
        startAndDim()
        time.advance(by: 4000)
        assertDark()
        time.advance(by: 0.05)
        lastInput = time.now
        time.advance(by: 0.1)
        assertLit()
        time.advance(by: 290)
        assertLit()
        time.advance(by: 10)
        assertDark()
    }

    func testTheCoverStaysUntilTheBacklightIsBackSoTheScreenComesOnAtOnce() {
        startAndDim()
        displays.screens["b"]?.isStuck = true  // another app holds it down and fades it in
        lastInput = time.now
        time.advance(by: 0.1)
        XCTAssertFalse(dimmer.isDimmed)
        XCTAssertTrue(cover.isShown)
        displays.screens["b"]?.isStuck = false
        displays.screens["b"]?.level = 0.39
        time.advance(by: DisplayDimmer.revealInterval)
        XCTAssertFalse(cover.isShown)
    }

    func testTheCoverGivesUpWaitingForABacklightThatStaysDown() {
        startAndDim()
        displays.screens["b"]?.isStuck = true
        lastInput = time.now
        time.advance(by: 0.1)
        XCTAssertTrue(cover.isShown)
        time.advance(by: DisplayDimmer.revealTimeout + 0.05)
        XCTAssertFalse(cover.isShown)
    }

    func testEveryWayASessionEndsLightsTheDisplays() throws {
        for reason in [CaffeineSession.StopReason.userRequested, .expired, .lowBattery] {
            let session = CaffeineSession(assertion: MockSleepAssertion())
            let observer = session.$state.sink { [unowned self] state in
                conditions.sessionActive = state.isActive
                dimmer.refresh()
            }
            try session.start(.forever)
            time.advance(by: 300)
            assertDark()
            session.stop(reason: reason)
            assertLit()
            observer.cancel()
        }
    }

    func testSwitchingItOffLightsTheDisplays() {
        startAndDim()
        conditions.enabled = false
        dimmer.refresh()
        assertLit()
        time.advance(by: 1000)
        assertLit()
        XCTAssertNil(time.nextDelay)
    }

    func testAnUnrelatedChangeKeepsThemDark() {
        startAndDim()
        dimmer.refresh()
        assertDark()
    }

    func testQuittingLightsTheDisplays() {
        startAndDim()
        dimmer.appWillTerminate()
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(displays.level("b"), 0.4)
        let setCount = displays.setCount
        time.advance(by: 1000)
        XCTAssertEqual(displays.setCount, setCount)
    }

    func testSleepDisplaySleepAndUserSwitchingLightThemAndWakingGivesTheFullDelay() {
        for blocker in [DisplayDimmer.Blocker.macAsleep, .displaysAsleep, .otherUser] {
            lastInput = time.now
            dimmer.refresh()
            time.advance(by: 300)
            assertDark()
            dimmer.block(blocker)
            assertLit()
            time.advance(by: 1000)
            assertLit()
            dimmer.unblock(blocker)
            time.advance(by: 299)
            assertLit()
            time.advance(by: 1)
            assertDark()
            dimmer.block(blocker)
            dimmer.unblock(blocker)
        }
    }

    func testEveryReasonToWaitMustBeGone() {
        dimmer.block(.macAsleep)
        dimmer.block(.displaysAsleep)
        dimmer.unblock(.macAsleep)
        time.advance(by: 1000)
        assertLit()
        dimmer.unblock(.displaysAsleep)
        time.advance(by: 300)
        assertDark()
    }

    func testADisplayThatSleptThroughTheRestoreGetsItsLevelWhenItWakes() {
        startAndDim()
        displays.screens["a"]?.isOnline = false
        dimmer.block(.displaysAsleep)
        time.advance(by: 500)
        XCTAssertEqual(displays.level("a"), 0)
        displays.screens["a"]?.isOnline = true
        dimmer.unblock(.displaysAsleep)
        time.advance(by: 1)
        assertLit()
    }

    // MARK: Connecting and disconnecting

    func testSecondMonitorResetsFirstNearEndOfReconnectWindow() {
        startAndDim()
        displays.screens["a"]?.isOnline = false
        displays.screens["b"]?.isOnline = false
        lastInput = time.now
        time.advance(by: 100)
        guardian.isEnabled = false  // The app handles the journal itself on reconnect.
        displays.screens["a"]?.isOnline = true
        dimmer.displaysDidChange()
        time.advance(by: 2.9)
        XCTAssertEqual(displays.level("a"), 0.8)
        displays.screens["a"]?.level = 0
        displays.screens["b"]?.isOnline = true
        dimmer.displaysDidChange()
        time.advance(by: 1)
        assertLit()
        time.advance(by: 5)
        XCTAssertNil(journal.stored)
    }

    func testADisplayConnectedWhileDarkGoesDarkToo() {
        startAndDim()
        displays.screens["c"] = FakeDisplays.Screen(level: 0.9)
        dimmer.displaysDidChange()
        XCTAssertEqual(cover.showCount, 2)  // covered at once, its brightness a moment later
        XCTAssertEqual(displays.level("c"), 0.9)
        time.advance(by: 1)
        XCTAssertEqual(displays.level("c"), 0)
        lastInput = time.now
        time.advance(by: 0.1)
        XCTAssertEqual(displays.level("c"), 0.9)
    }

    func testADisplayDisconnectedWhileDarkGetsItsLevelWhenItReturns() {
        startAndDim()
        displays.screens["a"]?.isOnline = false
        dimmer.displaysDidChange()
        time.advance(by: 5)
        lastInput = time.now
        time.advance(by: 200)
        XCTAssertEqual(displays.level("a"), 0)
        displays.screens["a"]?.isOnline = true
        dimmer.displaysDidChange()
        XCTAssertEqual(cover.showCount, 2)
        time.advance(by: 1)
        assertLit()
    }

    // MARK: People who see the screen from elsewhere

    func testRemoteInputRemovesTheCoverButKeepsTheBacklightDown() {
        startAndDim()
        lastRemoteInput = time.now + 0.05
        time.advance(by: 10)
        XCTAssertFalse(cover.isShown)
        assertDark()
        dimmer.displaysDidChange()
        XCTAssertFalse(cover.isShown)
        lastInput = time.now
        time.advance(by: 0.1)
        assertLit()
    }

    func testTheCoverIsAwayWhileTheScreenIsWatched() {
        cover.isScreenWatched = true
        startAndDim()
        XCTAssertFalse(cover.isShown)
        cover.isScreenWatched = false
        time.advance(by: 0.1)
        XCTAssertTrue(cover.isShown)
        cover.isScreenWatched = true
        time.advance(by: 0.1)
        XCTAssertFalse(cover.isShown)
    }
}
