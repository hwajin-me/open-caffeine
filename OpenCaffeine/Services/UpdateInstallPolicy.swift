import Foundation

/// When a downloaded update may replace the running app by itself. A menu bar app is
/// hardly ever quit, so "install on quit" alone could leave an update waiting for weeks.
struct UpdateInstallPolicy {
    /// Nobody used the Mac for this long. Shorter than most dim delays, so the app isn't
    /// replaced while it keeps displays dark.
    static let idleTime: TimeInterval = 120
    static let checkInterval: TimeInterval = 60

    var idle: IdleTime
    var dialogIsOpen: Bool

    /// Also under a shut lid: the helper waits a minute for the new app before it sleeps
    /// the Mac (`SleepHelperCore.expectRelaunch`), and the app takes seconds.
    var mayInstall: Bool {
        min(idle.hardware, idle.session) >= Self.idleTime && !dialogIsOpen
    }
}
