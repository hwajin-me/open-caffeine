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

    /// True when the app was launched only to host the unit tests. Its normal
    /// startup (menu-bar item, global hot key, updater, login item) would then run
    /// against the developer's real Mac and preferences, so `AppDelegate` skips it.
    static func isRunningAsTestHost(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }
}
