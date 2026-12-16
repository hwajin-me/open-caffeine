import Combine
import Foundation
import IOKit.ps
import os.log

/// Where the Mac draws power from, and the battery charge (0 without a battery).
struct PowerStatus: Equatable {
    var onBattery: Bool
    var batteryPercent: Int
}

protocol PowerStatusProviding {
    func currentPowerStatus() -> PowerStatus
}

/// The charge is below the user's limit while running on battery power.
struct LowBattery: Equatable {
    var percent: Int
    var limit: Int
    /// Found by the check right after the user started a session.
    var justStarted = false
    /// Found because another of the user's Macs changed the limit: don't ask this one's
    /// user anything.
    var limitCameFromAnotherMac = false

    var summary: String { "Your battery is at \(percent)%, below your \(limit)% limit." }
}

/// Pure parsing of IOKit power-source descriptions into a battery snapshot.
enum BatterySnapshotParser {
    /// The Mac's own battery when it is listed (a UPS or other source can come first),
    /// else the first source with a capacity. Rounded like the menu bar shows it, and
    /// never 0 for a charge above it: 0 stands for "couldn't be read".
    static func parse(_ descriptions: [[String: AnyObject]]) -> (hasBattery: Bool, percent: Int) {
        let isInternal = { (desc: [String: AnyObject]) in
            desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
        for desc in descriptions.filter(isInternal) + descriptions.filter({ !isInternal($0) }) {
            if let maxCap = desc[kIOPSMaxCapacityKey] as? Int,
               let current = desc[kIOPSCurrentCapacityKey] as? Int,
               maxCap > 0 {
                let percent = Int((Double(current) / Double(maxCap) * 100).rounded())
                return (true, current > 0 ? max(1, percent) : 0)
            }
        }
        return (false, 0)
    }

    /// - Parameter providingType: `IOPSGetProvidingPowerSourceType`, e.g. `kIOPSBatteryPowerValue`.
    static func powerStatus(providingType: String?, descriptions: [[String: AnyObject]]) -> PowerStatus {
        PowerStatus(onBattery: providingType == kIOPSBatteryPowerValue, batteryPercent: parse(descriptions).percent)
    }
}

final class BatteryMonitor {
    private let log = Logger(subsystem: "com.opencaffeine", category: "battery")
    private let provider: PowerStatusProviding
    private let threshold: () -> Int
    private let limitCameFromAnotherMac: () -> Bool
    private let onLow: (LowBattery) -> Void
    private let onLimitSet: () -> Void
    private let onChange: () -> Void
    private var runLoopSource: CFRunLoopSource?
    private var thresholdObserver: AnyCancellable?

    init(
        provider: PowerStatusProviding = SystemBatteryProvider(),
        threshold: @escaping () -> Int,
        limitCameFromAnotherMac: @escaping () -> Bool = { false },
        onLow: @escaping (LowBattery) -> Void,
        onLimitSet: @escaping () -> Void = {},
        onChange: @escaping () -> Void = {}
    ) {
        self.provider = provider
        self.threshold = threshold
        self.limitCameFromAnotherMac = limitCameFromAnotherMac
        self.onLow = onLow
        self.onLimitSet = onLimitSet
        self.onChange = onChange
    }

    deinit { stopObserving() }

    /// Called synchronously by tests and by the IOPS callback (which runs on the main runloop).
    func evaluate() {
        onChange()
        checkCharge()
    }

    /// Set while the battery is too low for a session. Never on a power adapter: there
    /// the limit has nothing to protect. A charge of 0 means it couldn't be read.
    var lowBattery: LowBattery? {
        let limit = threshold()
        guard limit > 0 else { return nil }
        let power = provider.currentPowerStatus()
        guard power.onBattery, power.batteryPercent > 0, power.batteryPercent < limit else { return nil }
        return LowBattery(percent: power.batteryPercent, limit: limit)
    }

    /// A session just started: check now, not at the next battery reading.
    func sessionDidStart() {
        guard var lowBattery else { return }
        lowBattery.justStarted = true
        onLow(lowBattery)
    }

    private func checkCharge() {
        if let lowBattery { onLow(lowBattery) }
    }

    /// Checks the charge again when the threshold changes, so raising it above the
    /// current charge takes effect now rather than at the next battery reading.
    ///
    /// - Parameters:
    ///   - changes: Fires after any setting changed; ignored if the threshold didn't.
    ///   - settle: How long the threshold must stay put first, so dragging the slider
    ///     past the current charge and back doesn't end the session.
    func observeThreshold<Changes: Publisher>(
        changes: Changes,
        settle: RunLoop.SchedulerTimeType.Stride = 1
    ) where Changes.Failure == Never {
        thresholdObserver = changes
            .map { [threshold] _ in threshold() }
            .prepend(threshold())
            .removeDuplicates()
            .dropFirst()
            .debounce(for: settle, scheduler: RunLoop.main)
            .sink { [weak self] limit in
                self?.limitDidChange(to: limit)
            }
    }

    private func limitDidChange(to limit: Int) {
        let isRemote = limitCameFromAnotherMac()
        if var lowBattery {
            lowBattery.limitCameFromAnotherMac = isRemote
            onLow(lowBattery)
        }
        if limit > 0, !isRemote { onLimitSet() }
    }

    func startObserving() {
        stopObserving()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let source = IOPSNotificationCreateRunLoopSource(batteryPowerSourceDidChange, context)
            .takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)  // also while a dialog is open
        runLoopSource = source
    }

    func stopObserving() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
    }

    /// Bridges the capture-free C power-source callback to `evaluate()`.
    static func handleNotification(_ context: UnsafeMutableRawPointer?) {
        guard let context else { return }
        Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue().evaluate()
    }
}

/// Capture-free trampoline so it converts to a C function pointer for IOKit.
/// Invoked by IOKit on power-source changes; also exercised directly in tests.
func batteryPowerSourceDidChange(_ context: UnsafeMutableRawPointer?) {
    BatteryMonitor.handleNotification(context)
}
