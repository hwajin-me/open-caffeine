@testable import OpenCaffeine
import XCTest

// MARK: - Checking the lid after a release

extension SleepHelperCoreTests {
    private func holdAndRelease(by holder: Int = 1) {
        XCTAssertTrue(core.request(true, by: holder))
        XCTAssertTrue(core.request(false, by: holder))
    }

    func testAReleaseGivesTheLidAGracePeriod() {
        core.connectionOpened()
        holdAndRelease()
        XCTAssertFalse(control.disabled, "sleep itself is back right away")
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"))
        XCTAssertEqual(scheduled.map(\.delay), [3])
        runScheduled()
        XCTAssertEqual(control.calls.last, "sleepIfLidIsClosed")
    }

    /// The reported bug: stopping a session and starting another slept the Mac.
    func testHoldingSleepAgainCallsTheLidCheckOff() {
        core.connectionOpened()
        holdAndRelease()
        XCTAssertTrue(core.request(true, by: 1))
        runScheduled()
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"))
    }

    func testAnotherHolderCallsTheLidCheckOffToo() {
        core.connectionOpened()
        core.connectionOpened()
        holdAndRelease(by: 1)
        XCTAssertTrue(core.request(true, by: 2))
        runScheduled()
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"))
    }

    func testAnOldCheckDoesNotCutANewerGracePeriodShort() {
        core.connectionOpened()
        holdAndRelease()
        holdAndRelease()
        XCTAssertEqual(scheduled.count, 2)
        scheduled[0].work()
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"), "that check was for the first release")
        scheduled[1].work()
        XCTAssertEqual(control.calls.filter { $0 == "sleepIfLidIsClosed" }.count, 1)
    }

    /// The app quit or crashed: the helper must outlive the grace period to sleep the Mac.
    func testStaysUpUntilTheLidIsCheckedAfterTheAppIsGone() {
        core.connectionOpened()
        _ = core.request(true, by: 1)
        core.connectionClosed(1)
        core.idleCheck()
        XCTAssertEqual(idleCalls, 0)
        runScheduled()
        XCTAssertEqual(control.calls.last, "sleepIfLidIsClosed")
        XCTAssertEqual(idleCalls, 1)
    }

    /// A failed new hold leaves sleep stuck off: check the lid only once it is back.
    func testACheckDueWhileSleepIsStuckOffWaitsForTheRestore() {
        core.connectionOpened()
        holdAndRelease()
        control.pmsetWorks = false
        XCTAssertFalse(core.request(true, by: 1))
        scheduled.removeFirst().work()
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"))
        control.pmsetWorks = true
        runScheduled()  // the restore
        runScheduled()  // its lid check
        XCTAssertEqual(control.calls.last, "sleepIfLidIsClosed")
    }

    func testTerminatingDropsAWaitingLidCheck() {
        core.connectionOpened()
        holdAndRelease()
        core.terminate(attempts: 3, retryInterval: 1) { _ in }
        runScheduled()
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"))
    }

    /// The release's own retry may succeed between two termination attempts.
    func testARestoreRetryDuringTerminationDoesNotSleepTheMac() {
        core.connectionOpened()
        _ = core.request(true, by: 1)
        control.restoreWorks = false
        _ = core.request(false, by: 1)
        core.terminate(attempts: 3, retryInterval: 1) { _ in }
        control.restoreWorks = true
        runScheduled()
        runScheduled()
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"))
    }
}
