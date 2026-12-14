@testable import OpenCaffeine
import XCTest

final class ApprovalPollerTests: XCTestCase {
    private var waiting = true
    private var rechecks = 0
    private var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
    private lazy var poller = ApprovalPoller(
        isWaiting: { [unowned self] in waiting },
        recheck: { [unowned self] in rechecks += 1 },
        schedule: { [unowned self] delay, work in scheduled.append((delay, work)) }
    )

    func testChecksLessOftenAndThenStops() {
        poller.restart()
        var delays: [TimeInterval] = []
        while !scheduled.isEmpty, delays.count < 1000 {
            let next = scheduled.removeFirst()
            delays.append(next.delay)
            next.work()
        }
        XCTAssertEqual(delays.first, 3)
        XCTAssertEqual(delays.last, 15)
        XCTAssertEqual(delays.reduce(0, +), 600)
        XCTAssertEqual(rechecks, delays.count)
    }

    func testStopsOnceThereIsNothingToWaitFor() {
        poller.restart()
        waiting = false
        scheduled.removeFirst().work()
        XCTAssertEqual(rechecks, 1)
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testRestartingLeavesOneCheckRunning() {
        poller.restart()
        poller.restart()
        scheduled.removeFirst().work()
        XCTAssertEqual(rechecks, 0, "replaced")
        scheduled.removeFirst().work()
        XCTAssertEqual(rechecks, 1)
        XCTAssertEqual(scheduled.count, 1)
    }

    func testResumingChecksRightAway() {
        poller.resume()
        XCTAssertEqual(rechecks, 1)
        XCTAssertEqual(scheduled.map(\.delay), [3])
    }

    func testResumingDoesNothingWhenNotWaiting() {
        waiting = false
        poller.resume()
        XCTAssertEqual(rechecks, 0)
        XCTAssertTrue(scheduled.isEmpty)
    }
}
