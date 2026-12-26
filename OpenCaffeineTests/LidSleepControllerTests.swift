@testable import OpenCaffeine
import XCTest

final class LidSleepControllerTests: XCTestCase {
    var conditions = LidSleepConditions(
        enabled: true,
        sessionActive: true,
        helperApproved: true,
        power: PowerStatus(onBattery: false, batteryPercent: 80),
        thermal: .nominal
    )
    var helper: MockSleepDisabler!
    var system: MockSystemSleeper!
    /// What `Clamshell` would say: lid shut and macOS would sleep for it.
    var lidClosedAndShouldSleep = false
    var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
    /// What the kernel's `SleepDisabled` flag reads.
    var kernelSleepDisabled: Bool? = false
    var controller: LidSleepController!

    override func setUp() {
        super.setUp()
        helper = MockSleepDisabler()
        system = MockSystemSleeper()
        lidClosedAndShouldSleep = false
        scheduled = []
        kernelSleepDisabled = false
        controller = LidSleepController(
            conditions: { [unowned self] in self.conditions },
            helperIsApproved: { [unowned self] in self.conditions.helperApproved },
            helper: helper,
            system: system,
            closedLidShouldSleep: { [unowned self] in self.lidClosedAndShouldSleep },
            sleepDisabledNow: { [unowned self] in self.kernelSleepDisabled },
            schedule: { [unowned self] delay, work in self.scheduled.append((delay, work)) }
        )
    }

    func runScheduled() {
        let work = scheduled
        scheduled = []
        work.forEach { $0.work() }
    }

    // MARK: Following the policy

    func testBlocksLidSleepWhenThePolicyAllowsIt() {
        controller.refresh()
        XCTAssertEqual(controller.state, .active)
        XCTAssertEqual(helper.requests, [true])
    }

    func testAsksTheHelperOnlyWhenTheAnswerChanges() {
        controller.refresh()
        controller.refresh()
        XCTAssertEqual(helper.requests, [true])
    }

    func testPutsSleepBackWhenTheSessionEnds() {
        controller.refresh()
        conditions.sessionActive = false
        controller.refresh()
        XCTAssertEqual(controller.state, .off)
        XCTAssertEqual(helper.requests, [true, false])
    }

    func testPutsSleepBackWhenASafetyRuleKicksIn() {
        controller.refresh()
        conditions.thermal = .serious
        controller.refresh()
        XCTAssertEqual(controller.state, .paused(.tooHot))
        XCTAssertEqual(helper.requests, [true, false])
    }

    func testLeavesMacOSAloneWhenSleepWasNeverBlocked() {
        conditions.enabled = false
        controller.refresh()
        conditions.helperApproved = false
        conditions.enabled = true
        controller.refresh()
        XCTAssertEqual(controller.state, .needsApproval)
        XCTAssertEqual(helper.requests, [])
    }

    // MARK: One request at a time

    func testShowsActiveOnlyOnceTheHelperConfirms() {
        helper.defersReplies = true
        controller.refresh()
        XCTAssertEqual(controller.state, .off)
        helper.reply(true)
        XCTAssertEqual(controller.state, .active)
    }

    func testSendsOneRequestAtATime() {
        helper.defersReplies = true
        controller.refresh()
        conditions.sessionActive = false
        controller.refresh()
        XCTAssertEqual(helper.requests, [true], "waits for the reply on the wire")
        helper.reply(true)
        XCTAssertEqual(helper.requests, [true, false])
        helper.reply(true)
        XCTAssertEqual(controller.state, .off)
        XCTAssertEqual(helper.pendingReplies, 0)
    }

    /// A failed release says nothing reliable about what this app still holds (the
    /// helper may already have let go), so re-enabling asks for the hold again.
    func testAFailedReleaseIsNotTakenAsAHoldStillInPlace() {
        controller.refresh()
        helper.defersReplies = true
        conditions.sessionActive = false
        controller.refresh()
        conditions.sessionActive = true
        controller.refresh()
        helper.reply(false)
        XCTAssertEqual(helper.requests, [true, false, true], "the hold is asked for again, right away")
        helper.reply(true)
        XCTAssertEqual(controller.state, .active)

        conditions.sessionActive = false
        controller.refresh()
        helper.reply(true)
        XCTAssertEqual(controller.state, .off)
        runScheduled()
        XCTAssertEqual(helper.requests, [true, false, true, false], "no stale retry left behind")
    }

    func testALateReplyDoesNotOverrideANewerAnswer() {
        helper.defersReplies = true
        controller.refresh()
        conditions.sessionActive = false
        controller.refresh()
        helper.reply(true)
        XCTAssertEqual(helper.requests, [true, false])
        XCTAssertEqual(controller.state, .off)
        helper.reply(true)
        XCTAssertEqual(controller.state, .off)
        XCTAssertEqual(helper.pendingReplies, 0)
    }

    // MARK: Retrying

    func testRetriesARefusedRequestWithGrowingDelays() {
        helper.accepts = false
        controller.refresh()
        XCTAssertEqual(controller.state, .unavailable)
        XCTAssertEqual(scheduled.map(\.delay), [2])
        runScheduled()
        XCTAssertEqual(scheduled.map(\.delay), [4])
        runScheduled()
        XCTAssertEqual(scheduled.map(\.delay), [8])
        helper.accepts = true
        runScheduled()
        XCTAssertEqual(controller.state, .active)
        XCTAssertEqual(helper.requests, [true, true, true, true])
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testRetryDelayStopsGrowingAtAMinute() {
        helper.accepts = false
        controller.refresh()
        for _ in 0..<10 { runScheduled() }
        XCTAssertEqual(scheduled.map(\.delay), [60])
    }

    /// "Will retry" has to mean it: putting sleep back is retried on its own.
    func testRetriesPuttingSleepBackAndSaysSoMeanwhile() {
        controller.refresh()
        helper.accepts = false
        kernelSleepDisabled = true
        conditions.sessionActive = false
        controller.refresh()
        XCTAssertEqual(controller.state, .restoreFailed)
        helper.accepts = true
        runScheduled()
        XCTAssertEqual(helper.requests, [true, false, false])
        XCTAssertEqual(controller.state, .off)
    }

    /// The live scheduler: the retry really comes, on the main queue.
    func testByDefaultRetriesOnTheMainQueue() {
        let retried = expectation(description: "retried")
        helper.accepts = false
        helper.onRequest = { [unowned self] in
            guard helper.requests.count == 2 else { return }
            XCTAssertTrue(Thread.isMainThread)
            retried.fulfill()
        }
        let liveController = LidSleepController(
            conditions: { [unowned self] in self.conditions },
            helperIsApproved: { [unowned self] in self.conditions.helperApproved },
            helper: helper,
            system: system,
            closedLidShouldSleep: { false },
            sleepDisabledNow: { false }
        )
        liveController.refresh()
        wait(for: [retried], timeout: 5)
    }

    /// The warning is about sleep still being disabled; the kernel has the last word.
    func testNoWarningOnceTheKernelSaysSleepIsBack() {
        controller.refresh()
        helper.accepts = false
        kernelSleepDisabled = false
        conditions.sessionActive = false
        controller.refresh()
        XCTAssertEqual(controller.state, .off)
    }

    func testDroppingTheIdeaCancelsTheRetry() {
        helper.accepts = false
        controller.refresh()
        helper.accepts = true
        conditions.sessionActive = false
        controller.refresh()
        XCTAssertEqual(controller.state, .off)
        runScheduled()
        XCTAssertEqual(helper.requests, [true, false], "one release to be sure, then nothing more")
    }

    // MARK: A helper that never answers

    /// launchd that can't start the helper (stale registration) answers neither with a
    /// reply nor an error: the request must not hold every later one back.
    func testAnUnansweredRequestTimesOutAndIsRetried() {
        helper.defersReplies = true
        controller.refresh()
        XCTAssertEqual(scheduled.map(\.delay), [LidSleepController.replyTimeout])
        runScheduled()
        XCTAssertEqual(controller.state, .unavailable, "says lid-close sleep isn't blocked")
        XCTAssertEqual(helper.recoveries, [false], "drops the connection first")
        runScheduled()  // the retry
        XCTAssertEqual(helper.requests, [true, true])
        helper.reply(true)  // the reply to the request given up on
        XCTAssertEqual(controller.state, .unavailable, "a late reply to an abandoned request counts for nothing")
        helper.reply(true)
        XCTAssertEqual(controller.state, .active)
    }

    func testImmediateConnectionInvalidationCountsATimeoutOnce() {
        helper.defersReplies = true
        helper.onRecovery = { [weak controller] in controller?.helperInvalidated() }
        controller.refresh()
        runScheduled()
        XCTAssertEqual(scheduled.filter { $0.delay == 2 }.count, 1)
        XCTAssertFalse(scheduled.contains { $0.delay == 4 })
        runScheduled()
        XCTAssertEqual(helper.requests, [true, true])
    }

    func testRegistersTheHelperAgainOnceAfterRepeatedSilence() {
        helper.defersReplies = true
        controller.refresh()
        for _ in 0..<8 { runScheduled() }
        XCTAssertEqual(helper.recoveries.filter { $0 }.count, 1, "registered again once per run")
        XCTAssertEqual(helper.recoveries.prefix(2), [false, true])
    }

    func testAnAnsweredRequestLeavesNoTimeoutBehind() {
        helper.defersReplies = true
        controller.refresh()
        helper.reply(true)
        runScheduled()
        XCTAssertEqual(controller.state, .active)
        XCTAssertEqual(helper.recoveries, [])
        XCTAssertEqual(helper.requests, [true])
    }

    /// The connection went away with a request on the wire: a reply still queued from
    /// it can't confirm a hold that went with the connection.
    func testAReplyFromALostConnectionDoesNotConfirmTheHold() {
        helper.defersReplies = true
        controller.refresh()
        controller.helperInvalidated()
        XCTAssertNotEqual(controller.state, .active)
        helper.reply(true)  // queued before the invalidation reached the app
        XCTAssertNotEqual(controller.state, .active)
        runScheduled()  // the retry, with backoff
        XCTAssertEqual(helper.requests, [true, true])
        helper.reply(true)
        XCTAssertEqual(controller.state, .active)
    }
}
