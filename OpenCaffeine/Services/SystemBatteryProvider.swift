import Foundation
import IOKit.ps

/// Live battery readings via IOKit. The raw power-source fetch is an irreducible
/// system boundary and is excluded from the coverage gate; the parsing logic lives
/// in `BatterySnapshotParser` and is fully unit-tested.
struct SystemBatteryProvider: BatteryProvider, PowerStatusProviding {
    func currentBattery() -> (hasBattery: Bool, percent: Int) {
        BatterySnapshotParser.parse(Self.descriptions(in: IOPSCopyPowerSourcesInfo().takeRetainedValue()))
    }

    func currentPowerStatus() -> PowerStatus {
        let snapshot = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        return BatterySnapshotParser.powerStatus(providingType: type, descriptions: Self.descriptions(in: snapshot))
    }

    private static func descriptions(in snapshot: CFTypeRef) -> [[String: AnyObject]] {
        let sources = IOPSCopyPowerSourcesList(snapshot).takeRetainedValue() as [CFTypeRef]
        return sources.compactMap {
            IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: AnyObject]
        }
    }
}
