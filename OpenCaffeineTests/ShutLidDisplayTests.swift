@testable import OpenCaffeine
import XCTest

final class ShutLidDisplayTests: XCTestCase {
    private let time = ManualTime()
    private let display = MockDisplaySleeper()
    private var conditions = ShutLidConditions(
        lidIsShut: false, externalDisplayInUse: false, keepsMacAwake: true, isLit: true
    )
    private var changes: [ShutLidMode] = []
    private var panelID: UInt32? = 42
    private var requests: [Bool] = []
    private var succeeds = true
    private var monitor = true
    private var duringChange: ((Bool) -> Void)?
    private lazy var panel = ClosedLidPanel(
        hasMonitor: { [unowned self] in monitor },
        candidate: { [unowned self] in panelID },
        configure: { [unowned self] id, enabled in
            XCTAssertEqual(id, 42)
            requests.append(enabled)
            duringChange?(enabled)
            return succeeds
        }
    )
    private lazy var shutLid = ShutLidDisplay(
        conditions: { [unowned self] in conditions },
        display: display,
        panel: panel,
        clock: { [unowned self] in time.now },
        schedule: time.schedule,
        onChange: { [unowned self] in changes.append($0) }
    )

    func testOpeningDuringDisableRechecksAfterCommit() {
        conditions.externalDisplayInUse = true
        duringChange = { [unowned self] enabled in
            if !enabled {
                conditions.lidIsShut = false
                shutLid.refresh()
            }
        }
        shutTheLid()
        time.advance(by: 1)
        XCTAssertEqual(requests, [false, true])
    }

    func testVirtualScreenRemainingAfterUnplugRestoresPanel() {
        conditions.externalDisplayInUse = true
        shutTheLid()
        monitor = false
        panelID = nil
        shutLid.refresh()
        XCTAssertEqual(requests, [false, true])
    }

    func testRestoreLightsPanelBeforeSleepDecision() {
        conditions.externalDisplayInUse = true
        shutTheLid()
        conditions.externalDisplayInUse = false
        conditions.isLit = false
        duringChange = { [unowned self] enabled in conditions.isLit = enabled }
        shutLid.refresh()
        XCTAssertEqual(display.sleepCount, 1)
    }

    func testRestoreRetriesWithoutDisplayEventsAndStopsAfterSuccess() {
        conditions.externalDisplayInUse = true
        shutTheLid()
        panelID = nil
        conditions.lidIsShut = false
        succeeds = false
        shutLid.refresh()
        time.advance(by: 0.5)
        XCTAssertEqual(requests, [false, true, true])
        succeeds = true
        time.advance(by: 60)
        XCTAssertEqual(requests, [false, true, true, true])
        XCTAssertNil(time.nextDelay)
    }

    func testClosingAgainCancelsRestore() {
        conditions.externalDisplayInUse = true
        shutTheLid()
        panelID = nil
        conditions.lidIsShut = false
        succeeds = false
        shutLid.refresh()
        shutTheLid()
        time.advance(by: 60)
        XCTAssertEqual(requests, [false, true])
    }

    func testExternalMonitorKeepsWorkingAndOpeningRestoresOnlyOurPanel() {
        conditions.externalDisplayInUse = true
        conditions.staysUnlocked = true
        shutTheLid()
        panelID = nil
        shutLid.refresh()
        XCTAssertEqual(requests, [false])
        XCTAssertEqual(display.sleepCount, 0)
        XCTAssertTrue(changes.isEmpty)
        conditions.lidIsShut = false
        shutLid.refresh()
        shutLid.refresh()
        XCTAssertEqual(requests, [false, true])
    }

    func testNoRestoreAfterFailedDisableAndRetryFailedRestoreOnUnplug() {
        conditions.externalDisplayInUse = true
        succeeds = false
        shutTheLid()
        conditions.onConsole = false
        shutLid.refresh()
        XCTAssertEqual(requests, [false])
        conditions.onConsole = true
        succeeds = true
        shutLid.refresh()
        conditions.externalDisplayInUse = false
        succeeds = false
        shutLid.refresh()
        succeeds = true
        shutLid.refresh()
        XCTAssertEqual(requests, [false, false, true, true])
        XCTAssertEqual(display.sleepCount, 1)
    }

    func testPanelLeftAloneWithoutLidModeOrActiveCandidate() {
        conditions.externalDisplayInUse = true
        conditions.keepsMacAwake = false
        shutTheLid()
        conditions.keepsMacAwake = true
        panelID = nil
        shutLid.refresh()
        conditions.lidIsShut = false
        shutLid.refresh()
        XCTAssertTrue(requests.isEmpty)
    }

    private func shutTheLid() {
        conditions.lidIsShut = true
        shutLid.refresh()
    }

    func testShuttingTheLidTurnsTheDisplayOff() {
        shutTheLid()
        XCTAssertEqual(display.sleepCount, 1)
        XCTAssertEqual(changes, [.displayOff])
        conditions.isLit = false
        time.advance(by: 3600)
        XCTAssertEqual(display.sleepCount, 1)
        XCTAssertNil(time.nextDelay, "nothing left running")
    }

    func testOpeningItAgainIsReported() {
        shutTheLid()
        conditions.lidIsShut = false
        shutLid.refresh()
        XCTAssertEqual(changes, [.displayOff, .notAlone])
        time.advance(by: 3600)
        XCTAssertEqual(display.sleepCount, 1)
    }

    /// Lid mode took effect, or a session started, with the lid already shut.
    func testLidModeStartingUnderAShutLid() {
        conditions.keepsMacAwake = false
        shutTheLid()
        XCTAssertEqual(display.sleepCount, 0)
        conditions.keepsMacAwake = true
        shutLid.refresh()
        XCTAssertEqual(display.sleepCount, 1)
    }

    func testUnpluggingTheMonitorWhileShut() {
        conditions.externalDisplayInUse = true
        shutTheLid()
        XCTAssertEqual(display.sleepCount, 0)
        conditions.externalDisplayInUse = false
        shutLid.displaysDidChange()
        XCTAssertEqual(display.sleepCount, 0, "it may be back in a moment")
        time.advance(by: 2)
        XCTAssertEqual(display.sleepCount, 1)
    }

    /// A dock that resets must not leave its user in the dark.
    func testAMonitorThatIsBackInAMomentChangesNothing() {
        conditions.externalDisplayInUse = true
        shutTheLid()
        conditions.externalDisplayInUse = false
        shutLid.displaysDidChange()
        time.advance(by: 1)
        conditions.externalDisplayInUse = true
        shutLid.displaysDidChange()
        time.advance(by: 60)
        XCTAssertEqual(display.sleepCount, 0)
        XCTAssertEqual(changes, [])
    }

    func testPluggingAMonitorInCountsAtOnce() {
        shutTheLid()
        conditions.isLit = false
        conditions.externalDisplayInUse = true
        shutLid.displaysDidChange()
        XCTAssertEqual(changes, [.displayOff, .notAlone])
        XCTAssertEqual(display.wakeCount, 1)
    }

    func testSomethingWakingTheDisplay() {
        shutTheLid()
        conditions.isLit = false
        time.advance(by: 1000)
        conditions.isLit = true
        shutLid.displaysDidChange()
        XCTAssertEqual(display.sleepCount, 2)
    }

    /// Turning off and waking up must not chase each other.
    func testGivesWayToWhateverKeepsWakingTheDisplay() {
        shutTheLid()
        for _ in 0..<3600 {
            shutLid.displaysDidChange()
            time.advance(by: 1)
        }
        XCTAssertLessThan(display.sleepCount, 20)
        XCTAssertGreaterThan(display.sleepCount, 5)
    }

    func testSurvivesAFailure() {
        display.error = NSError(domain: "test", code: 1)
        shutTheLid()
        time.advance(by: 5)
        XCTAssertEqual(display.sleepCount, 2, "tried again")
    }

    /// "Don't lock with the lid closed": the display is left on (turning it off locks).
    func testKeptUnlockedLeavesTheDisplayOn() {
        conditions.staysUnlocked = true
        shutTheLid()
        time.advance(by: 3600)
        XCTAssertEqual(display.sleepCount, 0)
        XCTAssertEqual(changes, [.keptUnlocked])
        XCTAssertEqual(shutLid.mode, .keptUnlocked)
        XCTAssertTrue(shutLid.isAlone)
    }

    /// Switching the setting with the lid shut takes effect at once.
    func testSwitchingToTurningItOffWithTheLidShut() {
        conditions.staysUnlocked = true
        shutTheLid()
        conditions.staysUnlocked = false
        shutLid.refresh()
        XCTAssertEqual(changes, [.keptUnlocked, .displayOff])
        XCTAssertEqual(display.sleepCount, 1)
        XCTAssertEqual(display.wakeCount, 0)
    }
}
