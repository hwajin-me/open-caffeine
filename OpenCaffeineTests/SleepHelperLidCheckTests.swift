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

// MARK: - Updates and a deleted app

extension SleepHelperCoreTests {
    /// Sleep is back at once even then; only the shut lid waits longer.
    func testAnUpdateGivesTheNewAppTimeToTakeOver() {
        core.connectionOpened()
        _ = core.request(true, by: 1)
        core.expectRelaunch(of: 1)
        core.connectionClosed(1)
        XCTAssertFalse(control.disabled)
        XCTAssertFalse(control.hasMarker)
        XCTAssertEqual(scheduled.map(\.delay), [60])
        core.connectionOpened()
        XCTAssertTrue(core.request(true, by: 2))
        runScheduled()
        XCTAssertFalse(control.calls.contains("sleepIfLidIsClosed"))
    }

    func testAnUpdateThatNeverComesBackEndsInSleep() {
        core.connectionOpened()
        _ = core.request(true, by: 1)
        core.expectRelaunch(of: 1)
        core.connectionClosed(1)
        runScheduled()
        XCTAssertEqual(control.calls.last, "sleepIfLidIsClosed")
        XCTAssertEqual(idleCalls, 1)
    }

    func testAnUpdateThatDidNotHappenChangesNothing() {
        core.connectionOpened()
        core.expectRelaunch(of: 1)
        _ = core.request(true, by: 1)
        core.connectionClosed(1)
        XCTAssertEqual(scheduled.map(\.delay), [3])
    }

    /// Deleted while running: the app itself still lives and keeps its connection.
    func testADeletedAppLosesItsHold() {
        core.connectionOpened()
        _ = core.request(true, by: 1)
        core.appWasDeleted()
        XCTAssertFalse(control.disabled)
        XCTAssertFalse(core.request(true, by: 1), "nobody could undo it")
        XCTAssertEqual(idleCalls, 0)
        runScheduled()
        XCTAssertEqual(control.calls.last, "sleepIfLidIsClosed")
        XCTAssertEqual(idleCalls, 1, "leaves although the app is still connected")
    }

    func testADeletedAppWithoutAHoldJustEndsTheHelper() {
        core.connectionOpened()
        core.appWasDeleted()
        XCTAssertEqual(control.calls, [])
        XCTAssertEqual(idleCalls, 1)
    }

    func testDeletionRetriesSettingsCleanupWithoutBlockingSleepOrAcceptingNewHolds() {
        core.connectionOpened()
        XCTAssertTrue(core.request(true, by: 1))
        var attempts = 0
        core.appWasDeleted {
            attempts += 1
            return attempts == 3
        }
        core.appWasDeleted { XCTFail("duplicate cleanup"); return true }
        XCTAssertFalse(control.disabled)
        XCTAssertFalse(core.request(true, by: 2))
        runScheduled()
        core.connectionClosed(1)
        XCTAssertEqual(idleCalls, 0)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(scheduled.map(\.delay), [10])
        runScheduled()
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(idleCalls, 1)
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testShutdownCancelsPendingDeletionRetry() {
        var attempts = 0
        core.appWasDeleted {
            attempts += 1
            return false
        }
        core.terminate(attempts: 1, retryInterval: 1) { XCTAssertTrue($0) }
        runScheduled()
        XCTAssertEqual(attempts, 1)
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testTheHelperStaysUntilSleepIsBackAfterTheAppWasDeleted() {
        core.connectionOpened()
        _ = core.request(true, by: 1)
        control.restoreWorks = false
        core.appWasDeleted()
        runScheduled()
        XCTAssertEqual(idleCalls, 0)
        control.restoreWorks = true
        runScheduled()
        runScheduled()
        XCTAssertEqual(idleCalls, 1)
        XCTAssertFalse(control.disabled)
    }

    func testTheAppIsDeletedOnlyWhenMissingTwice() throws {
        let helper = URL(filePath: "/Applications/Open Caffeine.app/Contents/MacOS/OpenCaffeineHelper")
        var watch = try XCTUnwrap(AppBundleWatch(executable: helper))
        XCTAssertEqual(watch.bundle.path, "/Applications/Open Caffeine.app")
        let seen = [true, false, true, false, false].map { watch.isGone(exists: $0) }
        XCTAssertEqual(seen, [false, false, false, false, true])
        XCTAssertNil(AppBundleWatch(executable: URL(filePath: "/usr/local/bin/OpenCaffeineHelper")))
    }
}
