@testable import OpenCaffeine
import XCTest

/// The level written down when a dimming starts is the one the displays go back to.
final class BrightnessRecordedLevelTests: XCTestCase {
    private let time = ManualTime()
    private lazy var journal = FakeJournal(log: DimmingLog())

    private func makeDimmer(_ displays: FakeDisplays) -> BrightnessDimmer {
        BrightnessDimmer(
            control: displays, journal: journal, guardian: FakeGuardian(displays, journal: journal, time: time),
            owner: "app", clock: { [time] in time.now }, schedule: time.schedule
        )
    }

    /// Something (the monitor, or an app syncing brightness) lights a display to full as it
    /// leaves black: the first passes put the recorded level back.
    func testADisplayLitToFullOnRestoreGetsItsRecordedLevel() {
        let displays = FakeDisplays(["a": 0.6])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        XCTAssertEqual(displays.level("a"), 0)
        dimmer.restore()
        displays.screens["a"]?.level = 1
        time.advance(by: 0.25)
        XCTAssertEqual(displays.level("a"), 0.6)
    }

    /// A brightness key turned up one step right after the dimming ended: that step stays.
    func testABrightnessStepRightAfterRestoreStays() {
        let displays = FakeDisplays(["a": 0.5])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        displays.screens["a"]?.level = 0.5625
        time.advance(by: 5)
        XCTAssertEqual(displays.level("a"), 0.5625)
    }

    /// Displays that come back later aren't the restore right after a dimming: a level the
    /// user chose meanwhile, full or not, stays.
    func testALeftoverRestoreLeavesAFullLevelAlone() {
        let displays = FakeDisplays(["a": 0.6])
        XCTAssertEqual(
            BrightnessRestoration.pass(
                [DimmedDisplay(id: "a", hardware: "a", level: 0.6)], on: displays, attempt: 0
            ).count, 1
        )
        displays.screens["a"]?.level = 1
        _ = BrightnessRestoration.pass([DimmedDisplay(id: "a", hardware: "a", level: 0.6)], on: displays, attempt: 0)
        XCTAssertEqual(displays.level("a"), 1)
    }

    /// Later than the first passes, a brighter level is the user's choice and stays.
    func testABrighterLevelAfterTheFirstPassesStays() {
        let displays = FakeDisplays(["a": 0.6])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        time.advance(by: 0.25 + 1 + 2)
        displays.screens["a"]?.level = 1
        time.advance(by: 30)
        XCTAssertEqual(displays.level("a"), 1)
    }

    /// Unplugged while dark and plugged into another port, where macOS gives it a new UUID
    /// and full brightness: it gets the level it had before the dimming.
    func testADisplayBackUnderANewIDGetsItsRecordedLevel() {
        let displays = FakeDisplays(["a": 0.6])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        displays.screens["a"]?.isOnline = false
        dimmer.forgetAbsentDisplays()
        displays.screens["a2"] = FakeDisplays.Screen(level: 1, hardware: "hw-a")
        dimmer.darken()
        XCTAssertEqual(displays.level("a2"), 0)
        dimmer.restore()
        XCTAssertEqual(displays.level("a2"), 0.6)
        time.advance(by: 60)
        XCTAssertEqual(displays.level("a2"), 0.6)
    }

    /// A display that wakes after the restore began, during the first passes, and jumps to
    /// full keeps the hold when displays change.
    func testDisplaysChangingDuringTheRestoreKeepTheHold() {
        let displays = FakeDisplays(["a": 0.6])
        let dimmer = makeDimmer(displays)
        dimmer.darken()
        dimmer.restore()
        dimmer.restoreLeftovers()
        displays.screens["a"]?.level = 1
        time.advance(by: 0.25)
        XCTAssertEqual(displays.level("a"), 0.6)
    }
}
