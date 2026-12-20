import Foundation
import IOKit.ps

/// Where the Mac draws power from, and the battery charge (0 without a battery).
struct PowerStatus: Equatable {
    var onBattery: Bool
    var batteryPercent: Int
}

protocol PowerStatusProviding {
    func currentPowerStatus() -> PowerStatus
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

/// Why sleep is let through although something asks to block it.
enum LidSleepPauseReason: Equatable {
    case lowBattery
    case tooHot
}

/// Blocking all sleep is only safe with charge left and a Mac that isn't hot. The same
/// for the app (lid closed) and for the helper (nobody logged in).
enum SleepBlockSafety {
    /// On battery, below this charge the Mac may sleep again.
    static let minimumBatteryPercent = 20

    static func pauseReason(power: PowerStatus, thermal: ProcessInfo.ThermalState) -> LidSleepPauseReason? {
        if thermal == .serious || thermal == .critical { return .tooHot }
        if power.onBattery, power.batteryPercent < minimumBatteryPercent { return .lowBattery }
        return nil
    }
}
