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
        var fallback: Int?
        for desc in descriptions {
            guard let maxCap = desc[kIOPSMaxCapacityKey] as? Int,
                  let current = desc[kIOPSCurrentCapacityKey] as? Int, maxCap > 0 else { continue }
            let bounded = min(max(current, 0), maxCap)
            let percent = bounded > 0 ? max(1, Int((Double(bounded) / Double(maxCap) * 100).rounded())) : 0
            if desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType { return (true, percent) }
            if fallback == nil { fallback = percent }
        }
        return (fallback != nil, fallback ?? 0)
    }

    /// - Parameter providingType: `IOPSGetProvidingPowerSourceType`, e.g. `kIOPSBatteryPowerValue`.
    static func snapshot(
        providingType: String?, descriptions: [[String: AnyObject]]
    ) -> (power: PowerStatus, hasBattery: Bool) {
        let battery = parse(descriptions)
        let power = PowerStatus(onBattery: providingType == kIOPSBatteryPowerValue, batteryPercent: battery.percent)
        return (power, battery.hasBattery)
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
