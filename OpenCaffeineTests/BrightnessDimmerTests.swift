@testable import OpenCaffeine
import XCTest

final class BrightnessDimmerTests: XCTestCase {
    private let time = ManualTime()
    private let log = DimmingLog()
    private lazy var journal = FakeJournal(log: log)
    private lazy var guardian = FakeGuardian(log: log)

    private func makeDimmer(_ displays: FakeDisplays, owner: String = "app") -> BrightnessDimmer {
        BrightnessDimmer(
            control: displays, journal: journal, guardian: guardian, owner: owner, schedule: time.schedule
        )
    }

    func testTheOriginalIsSafeBeforeAnyDisplayIsTouched() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4], log: log)
        makeDimmer(displays).darken()
        XCTAssertEqual(log.events, ["guard", "save 2", "set a 0.0", "set b 0.0"])
        XCTAssertEqual(journal.stored?.owner, "app")
        XCTAssertEqual(journal.stored?.displays.map(\.level), [0.8, 0.4])
    }

    func testRestoresEveryLevelThenForgetsThem() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(displays.level("b"), 0.4)
        XCTAssertNotNil(journal.stored)
        time.advance(by: 2)
        XCTAssertNil(journal.stored)
        XCTAssertFalse(guardian.isRunning)
        XCTAssertNil(time.nextDelay)
    }

    func testWithoutAGuardOrAJournalNoDisplayIsTouched() {
        let displays = FakeDisplays(["a": 0.8])
        guardian.startFails = true
        makeDimmer(displays).darken()
        guardian.startFails = false
        journal.saveFails = true
        makeDimmer(displays).darken()
        XCTAssertEqual(displays.setCount, 0)
        XCTAssertFalse(guardian.isRunning)
    }

    func testADisplayThatIsDarkOrUnreadableIsLeftAlone() {
        let displays = FakeDisplays(["dark": 0.01, "odd": 0.5])
        displays.screens["odd"]?.isReadable = false
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        XCTAssertEqual(displays.setCount, 0)
        XCTAssertNil(journal.stored)
    }

    // MARK: Other apps and the brightness keys

    func testNeverDarkensADisplayAgainThatSomeoneBrightened() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.level = 0.5
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0.5)
        dimmer.restore()
        time.advance(by: 100)
        XCTAssertEqual(displays.level("a"), 0.5)
        XCTAssertEqual(displays.setCount, 1)
        XCTAssertNil(journal.stored)
    }

    func testABrightnessKeyThatActsAfterTheRestoreDoesNotLeaveItDark() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        time.advance(by: 0.3)
        displays.screens["a"]?.level = 1 / 16
        time.advance(by: 1)
        XCTAssertEqual(displays.level("a"), 0.8)
        time.advance(by: 3)
        XCTAssertNil(journal.stored)
    }

    // MARK: Failures

    func testARestoreThatDoesNotWorkIsRetriedForAMinuteAndThenWhenThingsChange() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.isStuck = true
        dimmer.restore()
        time.advance(by: 120)
        XCTAssertEqual(displays.setCount, 1 + 8)
        XCTAssertNil(time.nextDelay)
        XCTAssertTrue(guardian.isRunning)  // still needed if the app dies now
        XCTAssertEqual(journal.stored?.displays.first?.level, 0.8)

        displays.screens["a"]?.isStuck = false
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.8)
    }

    func testDarkeningAgainKeepsTheOriginalOfADisplayThatIsStillDark() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.isStuck = true
        dimmer.restore()
        dimmer.darken()
        XCTAssertEqual(journal.stored?.displays.map(\.level), [0.8])
        guardian.startFails = true  // neither does losing the guard forget it
        dimmer.restore()
        dimmer.darken()
        displays.screens["a"]?.isStuck = false
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.8)
    }

    func testDarkeningAgainRightAfterTheRestoreTakesTheNewLevel() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        displays.screens["a"]?.level = 0.6
        dimmer.darken()
        XCTAssertEqual(journal.stored?.displays.map(\.level), [0.6])
    }

    // MARK: Connecting and disconnecting

    func testANewDisplayIsDarkenedTooAndAnAbsentOneGetsItsLevelWhenItReturns() {
        let displays = FakeDisplays(["a": 0.8, "b": 0.4])
        displays.screens["b"]?.isOnline = false
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["b"]?.isOnline = true
        dimmer.darken()
        XCTAssertEqual(displays.level("b"), 0)

        displays.screens["a"]?.isOnline = false
        dimmer.restore()
        time.advance(by: 120)
        XCTAssertEqual(displays.level("b"), 0.4)
        XCTAssertEqual(journal.stored?.displays.map(\.id), ["a"])

        displays.screens["a"]?.isOnline = true
        dimmer.restore()
        time.advance(by: 2)
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertNil(journal.stored)
    }

    func testADisplayReconnectedWhileDarkIsDarkenedAgain() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.isOnline = false
        dimmer.darken()
        displays.screens["a"]?.isOnline = true
        displays.screens["a"]?.level = 0.7  // macOS gave it a level when it came back
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0)
        dimmer.restore()
        XCTAssertEqual(displays.level("a"), 0.7)
    }

    // MARK: Quitting and crashing

    func testQuittingRestoresAndLeavesTheCheckToTheGuard() {
        let displays = FakeDisplays(["a": 0.8])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.appWillTerminate()
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertTrue(guardian.isRunning)
        XCTAssertNotNil(journal.stored)
    }

    func testTheNextLaunchRestoresWhatACrashLeftDark() {
        let displays = FakeDisplays(["a": 0.8])
        makeDimmer(displays).darken()  // and then both the app and the guard are killed
        let relaunched = makeDimmer(displays, owner: "next")
        relaunched.restoreLeftovers()
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(journal.stored?.owner, "next")
        time.advance(by: 2)
        XCTAssertNil(journal.stored)
    }

    func testTheNextLaunchRestoresEvenWithoutAGuard() {
        let displays = FakeDisplays(["a": 0.8])
        makeDimmer(displays).darken()
        guardian.startFails = true
        makeDimmer(displays, owner: "next").restoreLeftovers()
        XCTAssertEqual(displays.level("a"), 0.8)
    }

    func testALaunchWithNothingLeftDoesNothing() {
        makeDimmer(FakeDisplays(["a": 0])).restoreLeftovers()
        XCTAssertTrue(log.events.isEmpty)
    }
}
