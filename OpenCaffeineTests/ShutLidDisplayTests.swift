@testable import OpenCaffeine
import XCTest

final class ShutLidDisplayTests: XCTestCase {
    private let time = ManualTime()
    private let display = MockDisplaySleeper()
    private var conditions = ShutLidConditions(
        lidIsShut: false, externalDisplayInUse: false, keepsMacAwake: true, isLit: true
    )
    private var changes: [ShutLidMode] = []
    private lazy var shutLid = ShutLidDisplay(
        conditions: { [unowned self] in conditions },
        display: display,
        clock: { [unowned self] in time.now },
        schedule: time.schedule,
        onChange: { [unowned self] in changes.append($0) }
    )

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
