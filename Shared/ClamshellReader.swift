import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Reads `Clamshell` from the system. Thin IOKit shim (excluded from the coverage
/// gate). No CoreGraphics: the root helper has no window server to ask.
extension Clamshell {
    /// `nil` on Macs without a lid.
    static func current() -> Clamshell? {
        guard let closed = RootDomain.flag(kAppleClamshellStateKey) else { return nil }
        return Clamshell(
            closed: closed,
            causesSleep: RootDomain.flag(kAppleClamshellCausesSleepKey) ?? true,
            externalDisplayConnected: hasExternalDisplay(framebuffers: framebuffers()),
            onACPower: onACPower()
        )
    }

    /// One entry per display output. `IOMobileFramebuffer` is the base class of the
    /// chip-specific ones (`AppleCLCD2` on M1), and matching includes subclasses.
    private static func framebuffers() -> [[String: Any]] {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOMobileFramebuffer")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [[String: Any]] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var properties: [String: Any] = [:]
            for key in [externalKey, displayAttributesKey, uuidKey] {
                properties[key] = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue()
            }
            found.append(properties)
        }
        return found
    }

    private static func onACPower() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        return IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String? == kIOPMACPowerKey
    }
}
