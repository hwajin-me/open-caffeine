import Combine
@testable import OpenCaffeine
import XCTest

final class BatteryMonitorTests: XCTestCase {
    func testNoCallbackWhenDisabled() {
        let provider = FakeBatteryProvider(hasBattery: true, percent: 5)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 0 }, onLow: { fired = true })
        monitor.evaluate()
        XCTAssertFalse(fired)
    }

    func testCallbackFiresBelowThreshold() {
        let provider = FakeBatteryProvider(hasBattery: true, percent: 9)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 10 }, onLow: { fired = true })
        monitor.evaluate()
        XCTAssertTrue(fired)
    }

    func testCallbackDoesNotFireAboveThreshold() {
        let provider = FakeBatteryProvider(hasBattery: true, percent: 25)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 10 }, onLow: { fired = true })
        monitor.evaluate()
        XCTAssertFalse(fired)
    }

    func testCallbackNeverFiresWithoutBattery() {
        let provider = FakeBatteryProvider(hasBattery: false, percent: 0)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 20 }, onLow: { fired = true })
        monitor.evaluate()
        XCTAssertFalse(fired)
    }

    /// Unplugging or a new charge reading must reach the lid-sleep policy too.
    func testReportsEveryPowerChange() {
        let provider = FakeBatteryProvider(hasBattery: true, percent: 50)
        var changes = 0
        let monitor = BatteryMonitor(provider: provider, threshold: { 0 }, onLow: {}, onChange: { changes += 1 })
        monitor.evaluate()
        monitor.evaluate()
        XCTAssertEqual(changes, 2)
    }

    /// Counts low-battery calls at 30% charge while `steps` set the threshold in turn.
    private func lowCalls(startingAt start: Int, steps: [Int]) -> Int {
        var threshold = start
        var calls = 0
        let changes = PassthroughSubject<Void, Never>()
        let monitor = BatteryMonitor(
            provider: FakeBatteryProvider(hasBattery: true, percent: 30),
            threshold: { threshold },
            onLow: { calls += 1 }
        )
        monitor.observeThreshold(changes: changes, settle: 0.05)
        for step in steps {
            threshold = step
            changes.send()
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return calls
    }

    func testRaisingTheThresholdAboveTheChargeTakesEffect() {
        XCTAssertEqual(lowCalls(startingAt: 10, steps: [50]), 1)
    }

    func testDraggingTheThresholdChecksOnlyWhereItEndsUp() {
        XCTAssertEqual(lowCalls(startingAt: 10, steps: [20, 40, 60]), 1)
        XCTAssertEqual(lowCalls(startingAt: 10, steps: [40, 20]), 0, "passed over the charge and came back")
    }

    func testOtherSettingsDoNotTriggerACheck() {
        XCTAssertEqual(lowCalls(startingAt: 50, steps: [50, 50]), 0)
    }

    func testHandleNotificationWithNilContextIsNoOp() {
        BatteryMonitor.handleNotification(nil)
    }

    func testHandleNotificationEvaluatesReferencedMonitor() {
        let provider = FakeBatteryProvider(hasBattery: true, percent: 5)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 10 }, onLow: { fired = true })
        BatteryMonitor.handleNotification(Unmanaged.passUnretained(monitor).toOpaque())
        XCTAssertTrue(fired)
    }

    func testPowerSourceTrampolineEvaluatesReferencedMonitor() {
        let provider = FakeBatteryProvider(hasBattery: true, percent: 1)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 5 }, onLow: { fired = true })
        batteryPowerSourceDidChange(Unmanaged.passUnretained(monitor).toOpaque())
        XCTAssertTrue(fired)
    }

    func testStartThenStopObservingIsIdempotent() {
        let monitor = BatteryMonitor(
            provider: FakeBatteryProvider(hasBattery: false, percent: 0),
            threshold: { 0 },
            onLow: {}
        )
        monitor.startObserving()
        monitor.startObserving()
        monitor.stopObserving()
        monitor.stopObserving()
    }
}

final class FakeBatteryProvider: BatteryProvider {
    var hasBattery: Bool
    var percent: Int
    init(hasBattery: Bool, percent: Int) {
        self.hasBattery = hasBattery
        self.percent = percent
    }
    func currentBattery() -> (hasBattery: Bool, percent: Int) {
        (hasBattery, percent)
    }
}
