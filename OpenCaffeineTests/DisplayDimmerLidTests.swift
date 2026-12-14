@testable import OpenCaffeine
import XCTest

extension DisplayDimmerTests {
    /// Opening the lid is somebody coming back, though no key was touched.
    func testOpeningTheLidLightsTheDisplaysAndStartsTheDelayOver() {
        startAndDim()
        dimmer.userIsBack()
        assertLit()
        time.advance(by: 299)
        assertLit()
        time.advance(by: 1)
        assertDark()
    }

    func testOpeningTheLidWithoutASessionDoesNothing() {
        conditions.sessionActive = false
        dimmer.refresh()
        dimmer.userIsBack()
        assertLit()
        XCTAssertNil(time.nextDelay)
    }

    /// Its display assertion would keep the built-in display lit under the lid.
    func testAShutLidEndsTheDimming() {
        startAndDim()
        dimmer.block(.shutLid)
        assertLit()
        time.advance(by: 1000)
        assertLit()
        dimmer.unblock(.shutLid)
        time.advance(by: 300)
        assertDark()
    }

    func testAGuardThatWasKilledIsReplacedWhileDark() {
        startAndDim()
        guardian.kill()
        assertDark()
        time.advance(by: 60)
        assertDark()
        XCTAssertEqual(journal.stored?.displays.map(\.level), [0.8, 0.4])
    }

    /// With nobody to help if the app dies as well, the hardware must not stay dark.
    func testWithoutAnotherGuardTheBrightnessComesBack() {
        startAndDim()
        guardian.isUnreachable = true
        guardian.kill(respawns: false)
        XCTAssertEqual(displays.level("a"), 0.8)
        XCTAssertEqual(displays.level("b"), 0.4)
        XCTAssertTrue(dimmer.isDimmed, "the black cover stays")
    }
}
