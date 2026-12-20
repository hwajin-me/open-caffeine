@testable import OpenCaffeine
import XCTest

// MARK: - Helper restarts and the lid

extension LidSleepControllerTests {
    /// The helper crashed and launchd restarted it (it put sleep back while recovering).
    func testReappliesTheHoldAfterTheHelperRestarts() {
        controller.refresh()
        controller.helperInterrupted()
        XCTAssertEqual(helper.requests, [true, true])
        XCTAssertEqual(controller.state, .active)
    }

    func testMakesSureSleepIsBackAfterARestartWhileOff() {
        controller.refresh()
        conditions.sessionActive = false
        controller.refresh()
        controller.helperInterrupted()
        XCTAssertEqual(helper.requests, [true, false, false])
    }

    /// Unregistered or refused: what this app holds is unknown now; the kernel's
    /// flag only decides whether to warn.
    func testAHelperThatIsGoneAndPutSleepBackHoldsNothing() {
        controller.refresh()
        conditions.helperApproved = false
        kernelSleepDisabled = false
        helper.accepts = false
        controller.helperInvalidated()
        XCTAssertEqual(controller.state, .needsApproval, "no warning: sleep is back")
        XCTAssertEqual(helper.requests, [true], "nobody to ask without approval")
    }

    /// Approval came back before the old connection's invalidation arrived: the
    /// kernel still says disabled, but the hold must come from the new connection.
    func testAskedAgainForTheHoldWhenStillWantedAfterTheHelperIsGone() {
        controller.refresh()
        kernelSleepDisabled = true
        controller.helperInvalidated()
        XCTAssertEqual(helper.requests, [true, true])
        XCTAssertEqual(controller.state, .active)
    }

    /// The helper went away while the app runs (approval revoked) with the lid shut:
    /// nothing may re-check the lid, so the app puts the Mac to sleep.
    func testSleepsAShutLidWhenTheHelperGoesAwayWhileTheAppRuns() {
        loseTheHelperWithTheLidShut()
        XCTAssertEqual(system.sleepCount, 0, "the hold could still come back")
        runScheduled()
        XCTAssertEqual(system.sleepCount, 1)
    }

    /// Approval revoked while this app holds sleep off and the lid is shut.
    private func loseTheHelperWithTheLidShut() {
        controller.refresh()
        lidClosedAndShouldSleep = true
        conditions.helperApproved = false
        helper.accepts = false
        controller.helperInvalidated()
    }

    /// A new helper took over the hold: the session goes on, so the Mac stays awake.
    func testDoesNotSleepWhenANewHelperTakesOverTheHold() {
        controller.refresh()
        lidClosedAndShouldSleep = true
        controller.helperInvalidated()
        runScheduled()
        XCTAssertEqual(controller.state, .active)
        XCTAssertEqual(system.sleepCount, 0)
    }

    /// Another loss during the wait must neither add a check nor push it back.
    func testLosingTheHelperTwiceSleepsTheMacOnce() {
        loseTheHelperWithTheLidShut()
        controller.helperInvalidated()
        XCTAssertEqual(scheduled.map(\.delay), [20])
        runScheduled()
        XCTAssertEqual(system.sleepCount, 1)
    }

    /// Every request without approval opens a connection that fails: send none.
    func testDoesNotKeepAskingWhileApprovalIsMissing() {
        loseTheHelperWithTheLidShut()
        for _ in 0..<5 {
            controller.refresh()
            runScheduled()
        }
        XCTAssertEqual(helper.requests, [true])
        XCTAssertTrue(scheduled.isEmpty)
    }

    /// A helper being stopped can take a while to put sleep back.
    func testWaitsForSleepToComeBackBeforeSleepingAShutLid() {
        kernelSleepDisabled = true
        loseTheHelperWithTheLidShut()
        runScheduled()
        XCTAssertEqual(system.sleepCount, 0)
        kernelSleepDisabled = false
        runScheduled()
        XCTAssertEqual(system.sleepCount, 1)
    }

    /// Losing the helper again later must not sleep a Mac the user has woken since.
    func testLaterRetriesDoNotSleepTheMacAgain() {
        loseTheHelperWithTheLidShut()
        runScheduled()
        controller.helperInvalidated()
        runScheduled()
        XCTAssertEqual(system.sleepCount, 1)
    }

    /// Lid mode was never on, or its release was confirmed: the shut lid is not this
    /// app's doing, so a revoked helper is no reason to sleep. The release sent to
    /// make sure fails too and must not count as a hold.
    func testLeavesAShutLidAloneWhenThisAppHeldNothing() {
        conditions.enabled = false
        lidClosedAndShouldSleep = true
        helper.accepts = false
        for _ in 0..<3 {
            controller.helperInvalidated()
            runScheduled()
        }
        XCTAssertEqual(system.sleepCount, 0)
    }

    func testLeavesAShutLidAloneOnceTheReleaseIsConfirmed() {
        controller.refresh()
        conditions.sessionActive = false
        controller.refresh()
        lidClosedAndShouldSleep = true
        controller.helperInvalidated()
        runScheduled()
        XCTAssertEqual(system.sleepCount, 0)
    }

    func testSleepsAShutLidWhenTheReleaseWasNeverConfirmed() {
        controller.refresh()
        helper.accepts = false
        conditions.sessionActive = false
        controller.refresh()
        lidClosedAndShouldSleep = true
        controller.helperInvalidated()
        runScheduled()
        XCTAssertEqual(system.sleepCount, 1)
    }

    /// Quitting or a system shutdown also closes the connection: no sleep then.
    func testDoesNotSleepTheMacWhileTheAppIsQuitting() {
        loseTheHelperWithTheLidShut()
        controller.appWillTerminate()
        runScheduled()
        XCTAssertEqual(system.sleepCount, 0)
    }

    func testDoesNotAskForSleepThatCannotHappen() {
        kernelSleepDisabled = true
        loseTheHelperWithTheLidShut()
        for _ in 0..<20 { runScheduled() }
        XCTAssertEqual(system.sleepCount, 0)
        XCTAssertTrue(scheduled.isEmpty, "gives up after a minute")
    }

    /// With the switch off the release must still reach an approved helper.
    func testTurningTheSwitchOffReleasesTheHold() {
        controller.refresh()
        conditions.enabled = false
        controller.refresh()
        XCTAssertEqual(helper.requests, [true, false])
    }

    func testLeavesAnOpenLidAwakeWhenTheHelperGoesAway() {
        loseTheHelperWithTheLidShut()
        lidClosedAndShouldSleep = false
        runScheduled()
        XCTAssertEqual(system.sleepCount, 0)
    }

    func testSurvivesASystemSleepFailure() {
        system.error = NSError(domain: "test", code: 4)
        loseTheHelperWithTheLidShut()
        runScheduled()
        XCTAssertEqual(system.sleepCount, 1)
    }

    func testAHelperThatIsGoneButLeftSleepDisabledIsShown() {
        controller.refresh()
        conditions.helperApproved = false
        kernelSleepDisabled = true
        helper.accepts = false
        controller.helperInvalidated()
        XCTAssertEqual(controller.state, .restoreFailed)
        XCTAssertEqual(helper.requests, [true])
        kernelSleepDisabled = false
        runScheduled()
        XCTAssertEqual(controller.state, .needsApproval, "the warning goes once sleep is back")
    }

    func testAnUnreadableFlagAfterTheHelperIsGoneIsTreatedAsUnknown() {
        controller.refresh()
        conditions.helperApproved = false
        kernelSleepDisabled = nil
        controller.helperInvalidated()
        XCTAssertEqual(controller.state, .needsApproval)
        conditions.helperApproved = true
        conditions.sessionActive = false
        controller.refresh()
        XCTAssertEqual(helper.requests, [true, false], "makes sure with a release once it can")
    }

    // MARK: A crash with a request on the wire

    /// The helper died before answering: that is no refusal, so no warning and no wait,
    /// in whichever order the two pieces of news arrive.
    func testACrashDuringARequestIsNotARefusal() {
        helper.defersReplies = true
        controller.refresh()
        controller.helperInterrupted()
        XCTAssertEqual(helper.requests, [true, true], "asked again right away")
        helper.reply(false)  // the first request's error
        XCTAssertEqual(controller.state, .off)
        XCTAssertTrue(scheduled.allSatisfy { $0.delay == LidSleepController.replyTimeout }, "no retry, only reply watches")
        helper.reply(true)
        XCTAssertEqual(controller.state, .active)
    }

    func testACrashReportedAfterTheFailedRequestAsksAgainRightAway() {
        helper.defersReplies = true
        controller.refresh()
        helper.reply(false)
        XCTAssertEqual(controller.state, .unavailable)
        controller.helperInterrupted()
        XCTAssertEqual(helper.requests, [true, true])
        XCTAssertEqual(controller.state, .off, "on its way")
        helper.reply(true)
        XCTAssertEqual(controller.state, .active)
    }
}
