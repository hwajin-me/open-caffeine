import IOKit.ps
@testable import OpenCaffeine
import XCTest

final class BatterySnapshotParserTests: XCTestCase {
    func testReturnsRoundedPercentForValidSource() {
        let descriptions: [[String: AnyObject]] = [[
            kIOPSMaxCapacityKey: 200 as AnyObject,
            kIOPSCurrentCapacityKey: 50 as AnyObject
        ]]
        let result = BatterySnapshotParser.parse(descriptions)
        XCTAssertTrue(result.hasBattery)
        XCTAssertEqual(result.percent, 25)
    }

    func testEmptyListReturnsNoBattery() {
        let result = BatterySnapshotParser.parse([])
        XCTAssertFalse(result.hasBattery)
        XCTAssertEqual(result.percent, 0)
    }

    func testSkipsSourcesWithoutValidCapacity() {
        let descriptions: [[String: AnyObject]] = [
            ["unrelated": 1 as AnyObject],
            [kIOPSMaxCapacityKey: 0 as AnyObject, kIOPSCurrentCapacityKey: 0 as AnyObject]
        ]
        XCTAssertFalse(BatterySnapshotParser.parse(descriptions).hasBattery)
    }

    private let halfFull: [[String: AnyObject]] = [[
        kIOPSMaxCapacityKey: 100 as AnyObject,
        kIOPSCurrentCapacityKey: 15 as AnyObject
    ]]

    func testPowerStatusOnBatteryCarriesTheCharge() {
        XCTAssertEqual(
            BatterySnapshotParser.snapshot(providingType: kIOPSBatteryPowerValue, descriptions: halfFull).power,
            PowerStatus(onBattery: true, batteryPercent: 15)
        )
    }

    /// Plugged in, a low charge is climbing — not a reason to let the Mac sleep.
    func testPowerStatusOnPowerAdapterIsNotOnBattery() {
        XCTAssertEqual(
            BatterySnapshotParser.snapshot(providingType: kIOPSACPowerValue, descriptions: halfFull).power,
            PowerStatus(onBattery: false, batteryPercent: 15)
        )
    }

    func testPowerStatusWithUnknownSourceIsNotOnBattery() {
        XCTAssertEqual(
            BatterySnapshotParser.snapshot(providingType: nil, descriptions: []).power,
            PowerStatus(onBattery: false, batteryPercent: 0)
        )
    }

    func testRoundsLikeTheMenuBarAndKeepsANearlyEmptyBatteryAboveZero() {
        func percent(_ current: Int, of max: Int) -> Int {
            BatterySnapshotParser.parse([[
                kIOPSMaxCapacityKey: max as AnyObject, kIOPSCurrentCapacityKey: current as AnyObject
            ]]).percent
        }
        XCTAssertEqual(percent(249, of: 1000), 25, "24.9% is shown as 25%")
        XCTAssertEqual(percent(244, of: 1000), 24)
        XCTAssertEqual(percent(3, of: 1000), 1, "a real charge is never read as 'unknown'")
        XCTAssertEqual(percent(0, of: 1000), 0)
    }

    func testPowerSnapshotBoundsOutOfRangeChargeAndKeepsPresence() {
        let source = [kIOPSCurrentCapacityKey: Int.max as AnyObject, kIOPSMaxCapacityKey: 1 as AnyObject]
        let full = BatterySnapshotParser.snapshot(providingType: kIOPSACPowerValue, descriptions: [source])
        XCTAssertTrue(full.hasBattery)
        XCTAssertEqual(full.power.batteryPercent, 100)
        XCTAssertFalse(BatterySnapshotParser.snapshot(providingType: nil, descriptions: []).hasBattery)
    }

    /// A UPS listed before the Mac's own battery is not the charge that counts.
    func testPrefersTheInternalBattery() {
        let descriptions: [[String: AnyObject]] = [
            [kIOPSTypeKey: kIOPSUPSType as AnyObject,
             kIOPSMaxCapacityKey: 100 as AnyObject, kIOPSCurrentCapacityKey: 90 as AnyObject],
            [kIOPSTypeKey: kIOPSInternalBatteryType as AnyObject,
             kIOPSMaxCapacityKey: 100 as AnyObject, kIOPSCurrentCapacityKey: 12 as AnyObject]
        ]
        XCTAssertEqual(BatterySnapshotParser.parse(descriptions).percent, 12)
    }
}
