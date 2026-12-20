import Foundation

/// When a downloaded update may replace the running app by itself. A menu bar app is
/// hardly ever quit, so "install on quit" alone could leave an update waiting for weeks.
struct UpdateInstallPolicy {
    /// Nobody used the Mac for this long. Shorter than most dim delays, so the app isn't
    /// replaced while it keeps displays dark.
    static let idleTime: TimeInterval = 120
    static let checkInterval: TimeInterval = 60

    var idle: IdleTime
    var sessionIsActive: Bool
    var lidIsShut: Bool
    var dialogIsOpen: Bool

    /// Not under a shut lid during a session: for a moment nothing but the helper's grace
    /// period would keep the Mac awake.
    var mayInstall: Bool {
        min(idle.hardware, idle.session) >= Self.idleTime && !dialogIsOpen && !(sessionIsActive && lidIsShut)
    }
}
