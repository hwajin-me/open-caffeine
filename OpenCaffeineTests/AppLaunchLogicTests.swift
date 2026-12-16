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

    func testWakesAsleepDisplaysOnlyForAStartedDisplayKeepingSession() {
        func wakes(
            _ started: Bool, _ keeps: Bool, _ asleep: Bool, _ nobodySees: Bool, idle: TimeInterval = 5
        ) -> Bool {
            AppLaunchLogic.wakesDisplays(
                started: started, keepsDisplayAwake: keeps, displaysAsleep: asleep, nobodySees: nobodySees,
                idleSeconds: idle
            )
        }
        XCTAssertTrue(wakes(true, true, true, false))
        XCTAssertFalse(wakes(true, true, false, false), "already lit")
        XCTAssertFalse(wakes(true, false, true, false), "the display may sleep")
        XCTAssertFalse(wakes(false, true, true, false), "no session")
        XCTAssertFalse(wakes(true, true, true, true), "shut lid, no external display")
        XCTAssertFalse(wakes(true, true, true, false, idle: 3600), "nobody there: an update relaunch overnight")
        XCTAssertFalse(wakes(true, true, true, false, idle: AppLaunchLogic.recentUseWindow))
        XCTAssertTrue(wakes(true, true, true, false, idle: AppLaunchLogic.recentUseWindow - 1))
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
