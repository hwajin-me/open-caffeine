@testable import OpenCaffeine
import XCTest

/// Requests that overlap, blockers in the middle of things, and a cover still waiting.
extension DisplayDimmerTests {
    func testRemovalLightsDisplaysAndCanResumeWithoutBypassingAnotherBlocker() {
        startAndDim()
        dimmer.block(.removal)
        assertLit()
        dimmer.block(.otherUser)
        dimmer.unblock(.removal)
        time.advance(by: 600)
        assertLit()
        dimmer.unblock(.otherUser)
        time.advance(by: 300)
        assertDark()
    }

    func testDimNowTwiceHoldsOneAssertionAndOneInputEndsIt() {
        conditions.enabled = false
        dimmer.dimNow()
        dimmer.dimNow()
        assertDark()
        XCTAssertEqual(assertion.acquireCount, 1)
        lastInput = time.now + 0.05
        time.advance(by: 1)
        assertLit()
        dimmer.dimNow()
        assertDark()
    }

    func testDimNowNeedsASessionAndNoBlocker() {
        conditions.sessionActive = false
        dimmer.dimNow()
        XCTAssertFalse(dimmer.isDimmed)
        conditions.sessionActive = true
        dimmer.block(.displaysAsleep)
        dimmer.dimNow()
        XCTAssertFalse(dimmer.isDimmed)
        XCTAssertFalse(assertion.isActive)
    }

    /// A Dim Now request ends with the blocker: it doesn't come back when the blocker goes.
    func testABlockerEndsDimNowForGood() {
        conditions.enabled = false
        dimmer.dimNow()
        assertDark()
        dimmer.block(.macAsleep)
        assertLit()
        dimmer.unblock(.macAsleep)
        time.advance(by: 600)
        assertLit()
    }

    func testSleepAndSwitchingUsersDismissEvenAPendingReveal() {
        startAndDim()
        displays.screens["a"]?.isStuck = true
        lastInput = time.now + 0.05
        time.advance(by: 0.2)
        XCTAssertTrue(cover.isShown)
        dimmer.block(.otherUser)
        XCTAssertFalse(cover.isShown)
        dimmer.unblock(.otherUser)
        dimmer.dimNow()
        XCTAssertTrue(cover.isShown)
        dimmer.block(.macAsleep)
        XCTAssertFalse(cover.isShown)
    }

    func testTheSessionEndingLightsDimNow() {
        conditions.enabled = false
        dimmer.dimNow()
        conditions.sessionActive = false
        dimmer.refresh()
        assertLit()
    }

    /// The backlight doesn't come back (another app holds it down): the cover gives up
    /// after the timeout instead of hiding the screen for good.
    func testTheCoverGivesUpWaitingForAStuckBacklight() {
        startAndDim()
        XCTAssertTrue(cover.isShown)
        displays.screens["a"]?.isStuck = true
        lastInput = time.now + 0.05
        time.advance(by: 0.2)
        XCTAssertFalse(dimmer.isDimmed)
        XCTAssertTrue(cover.isShown, "still waiting for the backlight")
        time.advance(by: DisplayDimmer.revealTimeout)
        XCTAssertFalse(cover.isShown)
    }

    /// Dark again while the cover still waits: the old wait mustn't uncover the new dark.
    func testDarkeningAgainCancelsAPendingReveal() {
        startAndDim()
        displays.screens["a"]?.isStuck = true
        lastInput = time.now + 0.05
        time.advance(by: 0.2)
        XCTAssertTrue(cover.isShown)
        displays.screens["a"]?.isStuck = false
        dimmer.dimNow()
        XCTAssertTrue(dimmer.isDimmed)
        time.advance(by: DisplayDimmer.revealTimeout + 0.5)
        XCTAssertTrue(cover.isShown, "the new dark keeps its cover")
    }
}
