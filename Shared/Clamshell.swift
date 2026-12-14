import Foundation

/// A MacBook's lid, and whether macOS should be asleep because it is shut. Used by
/// the app and the helper; `current()` (ClamshellReader) fills it in from IOKit.
struct Clamshell: Equatable {
    /// The lid is shut.
    var closed: Bool
    /// The kernel's `AppleClamshellCausesSleep`. Not enough on its own: it has been
    /// seen at "yes" with the lid shut, external displays in use and AC power.
    var causesSleep: Bool
    var externalDisplayConnected: Bool
    var onACPower: Bool

    /// Closed-display mode: Macs keep running shut with an external display on AC power.
    var inClosedDisplayMode: Bool { closed && externalDisplayConnected && onACPower }

    /// A shut lid that should have the Mac asleep.
    var shouldSleep: Bool { closed && causesSleep && !inClosedDisplayMode }

    /// Whether any of these `IOMobileFramebuffer` property sets is an external output
    /// with a monitor attached. Apple silicon lists every external output whether or
    /// not it is in use; only those with a monitor have `DisplayAttributes` and an
    /// `IOMFBUUID`. Either will do, in case macOS clears one while displays sleep.
    /// Intel Macs have no such services, which leaves the decision to `causesSleep`.
    static func hasExternalDisplay(framebuffers: [[String: Any]]) -> Bool {
        framebuffers.contains { framebuffer in
            guard framebuffer[externalKey] as? Bool == true else { return false }
            let attributes = framebuffer[displayAttributesKey] as? [String: Any] ?? [:]
            let uuid = framebuffer[uuidKey] as? String ?? ""
            return !attributes.isEmpty || !uuid.isEmpty
        }
    }

    static let externalKey = "external"
    static let displayAttributesKey = "DisplayAttributes"
    static let uuidKey = "IOMFBUUID"
}
