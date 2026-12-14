import AppKit
@testable import OpenCaffeine
import XCTest

final class AppLaunchLogicTests: XCTestCase {
    func testActivationPolicyRegularWhenDockVisible() {
        XCTAssertEqual(AppLaunchLogic.activationPolicy(forDockVisible: true), .regular)
    }

    func testActivationPolicyAccessoryWhenDockHidden() {
        XCTAssertEqual(AppLaunchLogic.activationPolicy(forDockVisible: false), .accessory)
    }

    func testLaunchSessionStartsOnlyWhenWantedAndTheBatteryAllows() {
        let low = LowBattery(percent: 10, limit: 20)
        XCTAssertEqual(AppLaunchLogic.launchSession(wanted: false, lowBattery: nil), .none)
        XCTAssertEqual(AppLaunchLogic.launchSession(wanted: false, lowBattery: low), .none)
        XCTAssertEqual(AppLaunchLogic.launchSession(wanted: true, lowBattery: nil), .start)
        XCTAssertEqual(AppLaunchLogic.launchSession(wanted: true, lowBattery: low), .batteryTooLow(low))
    }

    func testNormalLaunchIsNotATestHost() {
        XCTAssertFalse(AppLaunchLogic.isRunningAsTestHost(environment: [:]))
    }

    func testDetectsTheXCTestHostEnvironment() {
        let environment = ["XCTestConfigurationFilePath": "/tmp/OpenCaffeineTests.xctestconfiguration"]
        XCTAssertTrue(AppLaunchLogic.isRunningAsTestHost(environment: environment))
    }

    func testThisTestRunIsDetectedAsATestHost() {
        // Fails if a future Xcode stops setting the variable the check relies on.
        XCTAssertTrue(AppLaunchLogic.isRunningAsTestHost(environment: ProcessInfo.processInfo.environment))
    }
}
