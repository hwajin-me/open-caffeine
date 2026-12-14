import Combine
@testable import OpenCaffeine
import XCTest

final class BatteryMonitorTests: XCTestCase {
    func testNoCallbackWhenDisabled() {
        let provider = FakeBatteryProvider(percent: 5)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 0 }, onLow: { _ in fired = true })
        monitor.evaluate()
        XCTAssertFalse(fired)
    }

    func testCallbackFiresBelowThreshold() {
        let provider = FakeBatteryProvider(percent: 9)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 10 }, onLow: { _ in fired = true })
        monitor.evaluate()
        XCTAssertTrue(fired)
    }

    func testCallbackDoesNotFireAboveThreshold() {
        let provider = FakeBatteryProvider(percent: 25)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 10 }, onLow: { _ in fired = true })
        monitor.evaluate()
        XCTAssertFalse(fired)
    }

    func testCallbackNeverFiresWithoutBattery() {
        let provider = FakeBatteryProvider(onBattery: false, percent: 0)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 20 }, onLow: { _ in fired = true })
        monitor.evaluate()
        XCTAssertFalse(fired)
    }

    /// Settings promises the limit for battery power only.
    func testNeverLowOnAPowerAdapter() {
        let provider = FakeBatteryProvider(onBattery: false, percent: 15)
        var calls = 0
        let monitor = BatteryMonitor(provider: provider, threshold: { 20 }, onLow: { _ in calls += 1 })
        monitor.evaluate()
        monitor.sessionDidStart()
        XCTAssertEqual(calls, 0)
        provider.status.onBattery = true
        monitor.evaluate()
        XCTAssertEqual(calls, 1, "unplugged")
    }

    func testAnUnreadableChargeIsNotLow() {
        let monitor = BatteryMonitor(provider: FakeBatteryProvider(percent: 0), threshold: { 20 }, onLow: { _ in })
        XCTAssertNil(monitor.lowBattery)
    }

    func testChecksAsSoonAsASessionStarts() {
        let provider = FakeBatteryProvider(percent: 14)
        var found: [LowBattery] = []
        let monitor = BatteryMonitor(provider: provider, threshold: { 20 }, onLow: { found.append($0) })
        monitor.sessionDidStart()
        XCTAssertEqual(found, [LowBattery(percent: 14, limit: 20, justStarted: true)])
        monitor.evaluate()
        XCTAssertEqual(found.last, LowBattery(percent: 14, limit: 20))
        provider.status.batteryPercent = 20
        monitor.sessionDidStart()
        XCTAssertEqual(found.count, 2, "at the limit is not below it")
    }

    func testReportsALimitBeingSetButNotCleared() {
        var threshold = 0
        var limitsSet = 0
        let changes = PassthroughSubject<Void, Never>()
        let monitor = BatteryMonitor(
            provider: FakeBatteryProvider(percent: 80),
            threshold: { threshold },
            onLow: { _ in },
            onLimitSet: { limitsSet += 1 }
        )
        monitor.observeThreshold(changes: changes, settle: 0.02)
        for (limit, expected) in [(20, 1), (0, 1)] {
            threshold = limit
            changes.send()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(limitsSet, expected)
        }
    }

    /// Nobody at this Mac set the limit, so nobody gets asked about notifications. The
    /// limit itself still applies.
    func testLimitFromAnotherMacIsNotReportedAsSetHere() {
        var threshold = 0
        var isRemote = true
        var limitsSet = 0
        var found: [LowBattery] = []
        let changes = PassthroughSubject<Void, Never>()
        let monitor = BatteryMonitor(
            provider: FakeBatteryProvider(percent: 30),
            threshold: { threshold },
            limitCameFromAnotherMac: { isRemote },
            onLow: { found.append($0) },
            onLimitSet: { limitsSet += 1 }
        )
        monitor.observeThreshold(changes: changes, settle: 0.02)
        for (limit, remote) in [(40, true), (45, false)] {
            threshold = limit
            isRemote = remote
            changes.send()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(found.last?.limitCameFromAnotherMac, remote)
            XCTAssertEqual(limitsSet, remote ? 0 : 1)
        }
        XCTAssertEqual(found.count, 2)
    }

    /// Unplugging or a new charge reading must reach the lid-sleep policy too.
    func testReportsEveryPowerChange() {
        let provider = FakeBatteryProvider(percent: 50)
        var changes = 0
        let monitor = BatteryMonitor(provider: provider, threshold: { 0 }, onLow: { _ in }, onChange: { changes += 1 })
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
            provider: FakeBatteryProvider(percent: 30),
            threshold: { threshold },
            onLow: { _ in calls += 1 }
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
        let provider = FakeBatteryProvider(percent: 5)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 10 }, onLow: { _ in fired = true })
        BatteryMonitor.handleNotification(Unmanaged.passUnretained(monitor).toOpaque())
        XCTAssertTrue(fired)
    }

    func testPowerSourceTrampolineEvaluatesReferencedMonitor() {
        let provider = FakeBatteryProvider(percent: 1)
        var fired = false
        let monitor = BatteryMonitor(provider: provider, threshold: { 5 }, onLow: { _ in fired = true })
        batteryPowerSourceDidChange(Unmanaged.passUnretained(monitor).toOpaque())
        XCTAssertTrue(fired)
    }

    func testStartThenStopObservingIsIdempotent() {
        let monitor = BatteryMonitor(
            provider: FakeBatteryProvider(onBattery: false, percent: 0),
            threshold: { 0 },
            onLow: { _ in }
        )
        monitor.startObserving()
        monitor.startObserving()
        monitor.stopObserving()
        monitor.stopObserving()
    }
}

final class FakeBatteryProvider: PowerStatusProviding {
    var status: PowerStatus

    init(onBattery: Bool = true, percent: Int) {
        status = PowerStatus(onBattery: onBattery, batteryPercent: percent)
    }

    func currentPowerStatus() -> PowerStatus { status }
}
