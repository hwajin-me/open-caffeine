@testable import OpenCaffeine
import XCTest

final class LoggedOutAwakeControllerTests: XCTestCase {
    private var wanted = false
    private var approved = true
    private var saved = false
    private var sent: [Bool] = []
    private var replies: [(Bool) -> Void] = []
    private var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
    private var controller: LoggedOutAwakeController!

    override func setUp() {
        super.setUp()
        controller = LoggedOutAwakeController(
            wanted: { [unowned self] in wanted },
            helperIsApproved: { [unowned self] in approved },
            mayBeSaved: { [unowned self] in saved },
            send: { [unowned self] in
                sent.append($0)
                replies.append($1)
            },
            schedule: { [unowned self] in scheduled.append(($0, $1)) }
        )
    }

    private func runScheduled() {
        let work = scheduled
        scheduled = []
        work.forEach { $0.work() }
    }

    func testAMacThatNeverUsedItDoesNotStartTheHelper() {
        controller.refresh()
        XCTAssertEqual(sent, [])
    }

    func testRemovalCancelsPendingRetriesAndIgnoresOldRepliesUntilItFails() {
        wanted = true
        controller.refresh()
        replies[0](false)
        controller.setRemoving(true)
        controller.helperLost()
        controller.refresh()
        runScheduled()
        XCTAssertEqual(sent, [true])
        controller.setRemoving(false)
        XCTAssertEqual(sent, [true, true])
        controller.setRemoving(true)
        replies[1](true)
        runScheduled()
        controller.setRemoving(false)
        XCTAssertEqual(sent, [true, true, true])
    }

    func testSendsOnceAndStaysQuietOnceConfirmed() {
        wanted = true
        controller.refresh()
        controller.refresh()
        replies[0](true)
        controller.refresh()
        runScheduled()  // the timeout of an answered request
        XCTAssertEqual(sent, [true])
    }

    func testTurnsOffWhatAnEarlierRunLeftSaved() {
        saved = true
        controller.refresh()
        XCTAssertEqual(sent, [false])
    }

    func testWaitsForApproval() {
        wanted = true
        approved = false
        controller.refresh()
        XCTAssertEqual(sent, [])
        approved = true
        controller.refresh()
        XCTAssertEqual(sent, [true])
    }

    func testTurningItOnDoesNotWaitOutEarlierFailures() {
        saved = true
        controller.refresh()
        for index in 0..<5 {
            replies[index](false)
            runScheduled()
        }
        XCTAssertEqual(sent.count, 6)
        replies[5](false)  // a retry is now waiting
        wanted = true
        controller.refresh()
        XCTAssertEqual(sent.last, true)
    }

    func testFailedNewChoiceGetsItsOwnShortRetry() {
        saved = true
        controller.refresh()
        replies[0](false)
        runScheduled()
        replies[1](false)
        let stale = scheduled
        scheduled = []
        wanted = true
        controller.refresh()
        replies[2](false)
        XCTAssertEqual(scheduled.map(\.delay), [15, 2])
        stale.forEach { $0.work() }
        XCTAssertEqual(sent, [false, false, true])
        runScheduled()
        XCTAssertEqual(sent, [false, false, true, true])
    }

    func testAHelperRestartWithNothingAskedIsNoFailure() {
        wanted = true
        controller.refresh()
        replies[0](true)
        for index in 1...5 {
            scheduled = []
            controller.helperLost()
            XCTAssertEqual(scheduled.map(\.delay), [2])
            runScheduled()
            replies[index](true)
        }
        XCTAssertEqual(sent.count, 6)
    }

    func testASwitchMovedWhileWaitingIsSentNext() {
        wanted = true
        controller.refresh()
        wanted = false
        replies[0](true)
        XCTAssertEqual(sent, [true, false])
    }

    func testARefusalIsRetriedWithBackoff() {
        wanted = true
        controller.refresh()
        replies[0](false)
        XCTAssertEqual(scheduled.map(\.delay), [15, 2])
        controller.refresh()  // not before the retry
        XCTAssertEqual(sent, [true])
        runScheduled()
        XCTAssertEqual(sent, [true, true])
        replies[1](false)
        XCTAssertEqual(scheduled.map(\.delay), [15, 4])
    }

    func testAskingAgainWhenNothingAnswers() {
        wanted = true
        controller.refresh()
        runScheduled()  // timeout
        runScheduled()  // retry
        XCTAssertEqual(sent, [true, true])
        replies[0](true)  // late: says nothing about the second request
        controller.helperLost()
        runScheduled()
        XCTAssertEqual(sent, [true, true, true])
    }

    func testALostHelperIsToldAgainOnce() {
        wanted = true
        controller.refresh()
        replies[0](true)
        scheduled = []
        controller.helperLost()
        controller.helperLost()
        XCTAssertEqual(scheduled.count, 1)
        runScheduled()
        XCTAssertEqual(sent, [true, true])
    }

    func testNothingHappensOnceTheAppIsGone() {
        wanted = true
        controller.refresh()
        replies[0](false)
        controller = nil
        runScheduled()
        replies[0](true)
        XCTAssertEqual(sent, [true])
    }
}
