import AppKit

/// Pure launch-time decisions extracted from `AppDelegate` so they are testable
/// without driving the application lifecycle.
enum AppLaunchLogic {
    static func activationPolicy(forDockVisible visible: Bool) -> NSApplication.ActivationPolicy {
        visible ? .regular : .accessory
    }

    enum LaunchSession: Equatable {
        case none
        case start
        /// Wanted, but it would end right away.
        case batteryTooLow(LowBattery)
    }

    /// What becomes of a session to start at launch: after an update, or with "start a
    /// session when Open Caffeine opens".
    static func launchSession(wanted: Bool, lowBattery: LowBattery?) -> LaunchSession {
        guard wanted else { return .none }
        return lowBattery.map(LaunchSession.batteryTooLow) ?? .start
    }

    /// Whether to wake the displays after the launch session started. Its display
    /// assertion keeps a lit display on but doesn't light one already asleep, so
    /// without this "Awake" would sit behind a dark, locked screen.
    /// A shut lid with no external display in use has no screen to wake, and nobody
    /// to wake it for when the Mac has gone unused for a while (an update relaunching
    /// the app overnight): the session keeps the Mac awake either way, and the user's
    /// first touch lights the screen.
    static func wakesDisplays(
        started: Bool, keepsDisplayAwake: Bool, displaysAsleep: Bool, nobodySees: Bool,
        idleSeconds: TimeInterval
    ) -> Bool {
        started && keepsDisplayAwake && displaysAsleep && !nobodySees && idleSeconds < recentUseWindow
    }

    /// How recently the Mac must have been used for the launch session to wake its displays.
    static let recentUseWindow: TimeInterval = 120

    /// True when the app was launched only to host the unit tests. Its normal
    /// startup (menu-bar item, global hot key, updater, login item) would then run
    /// against the developer's real Mac and preferences, so `AppDelegate` skips it.
    static func isRunningAsTestHost(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }
}
