import Foundation
import IOKit.ps

/// Live battery readings via IOKit. The raw power-source fetch is an irreducible
/// system boundary and is excluded from the coverage gate; the parsing logic lives
/// in `BatterySnapshotParser` and is fully unit-tested.
struct SystemBatteryProvider: PowerStatusProviding {
    // IOKit returns NULL when power management doesn't answer: read as no battery, as
    // the root helper calls this too and mustn't crash.
    func currentBattery() -> (hasBattery: Bool, percent: Int) {
        BatterySnapshotParser.parse(Self.descriptions(in: IOPSCopyPowerSourcesInfo()?.takeRetainedValue()))
    }

    func currentPowerStatus() -> PowerStatus { snapshot().power }

    /// Use the same IOKit sample for presence, charge and power source.
    func snapshot() -> (power: PowerStatus, hasBattery: Bool) {
        let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let type = snapshot.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        return BatterySnapshotParser.snapshot(providingType: type, descriptions: Self.descriptions(in: snapshot))
    }

    private static func descriptions(in snapshot: CFTypeRef?) -> [[String: AnyObject]] {
        guard let snapshot, let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() else { return [] }
        let sources = list as [CFTypeRef]
        return sources.compactMap {
            IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: AnyObject]
        }
    }
}
