import Foundation
@testable import OpenCaffeine

/// Stands in for `pmset` and the marker file; records every call in order.
final class FakeSleepControl: SleepControlling {
    var calls: [String] = []
    var hasMarker = false
    var markerWritable = true
    var disableWorks = true
    var restoreWorks = true
    /// The setting as the fake kernel holds it.
    private(set) var disabled = false

    var pmsetWorks: Bool {
        get { disableWorks && restoreWorks }
        set {
            disableWorks = newValue
            restoreWorks = newValue
        }
    }

    func writeMarker() -> Bool {
        calls.append("writeMarker")
        guard markerWritable else { return false }
        hasMarker = true
        return true
    }

    func removeMarker() {
        calls.append("removeMarker")
        hasMarker = false
    }

    func setSleepDisabled(_ value: Bool) -> Bool {
        calls.append(value ? "disable" : "restore")
        let works = value ? disableWorks : restoreWorks
        if works { disabled = value }
        return works
    }

    var onLidCheck: () -> Void = {}

    func sleepIfLidIsClosed() {
        calls.append("sleepIfLidIsClosed")
        onLidCheck()
    }
}
