import IOKit.pwr_mgt
@testable import OpenCaffeine
import XCTest

final class SleepAssertionKindTests: XCTestCase {
    func testClosedLidModeTakesPrecedenceOverDisplayAndScreenSaverPreferences() {
        for wanted in [false, true] {
            XCTAssertEqual(SleepAssertionKind(keepDisplayAwake: wanted, lid: .displayOff), .systemOnly)
            XCTAssertEqual(SleepAssertionKind(keepDisplayAwake: wanted, lid: .keptUnlocked), .displayAndSystem)
        }
    }

    func testKeepDisplayAwakeMapsToDisplayAndSystem() {
        XCTAssertEqual(SleepAssertionKind(keepDisplayAwake: true), .displayAndSystem)
    }

    func testAllowDisplaySleepMapsToSystemOnly() {
        XCTAssertEqual(SleepAssertionKind(keepDisplayAwake: false), .systemOnly)
    }

    func testDisplayAndSystemHoldsDisplayAndSystemAssertionTypes() {
        XCTAssertEqual(
            SleepAssertionKind.displayAndSystem.ioKitAssertionTypes,
            [kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertPreventUserIdleSystemSleep]
        )
    }

    func testSystemOnlyHoldsOnlySystemAssertionType() {
        XCTAssertEqual(
            SleepAssertionKind.systemOnly.ioKitAssertionTypes,
            [kIOPMAssertPreventUserIdleSystemSleep]
        )
    }
}
