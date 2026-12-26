import Foundation

/// One menu-bar image: a style in its idle or awake form. Equal values look the
/// same, so the image is only replaced when this changes.
struct MenuBarIcon: Hashable {
    let style: MenuBarIconStyle
    let isAwake: Bool
}

/// Decides what the menu-bar button shows for a given session/settings state.
/// Extracted from `MenuBarController` so the display rules are unit-testable
/// without an `NSStatusItem`.
enum MenuBarIconModel {
    static func title(
        isActive: Bool,
        showCountdown: Bool,
        hideSeconds: Bool,
        remaining: TimeInterval?
    ) -> String {
        guard isActive, showCountdown else { return "" }
        return " " + CountdownFormatter.string(remaining: remaining, hideSeconds: hideSeconds)
    }

    static func icon(style: MenuBarIconStyle, state: SessionState) -> MenuBarIcon {
        MenuBarIcon(style: style, isAwake: state.isActive)
    }

    /// What VoiceOver reads for the menu-bar button: its name, then this value.
    static let accessibilityLabel = "Open Caffeine"

    /// With the time left in a timed session, in whole minutes rounded up: the menu bar
    /// shows it, so VoiceOver should say it too.
    static func accessibilityValue(isActive: Bool, remaining: TimeInterval? = nil) -> String {
        guard isActive else { return "Idle, your Mac can sleep" }
        guard let remaining else { return "Keeping your Mac awake" }
        let minutes = Int((max(remaining, 0) / 60).rounded(.up))
        let left = Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        return "Keeping your Mac awake, \(left) left"
    }

    /// When the title should refresh: first after `delay`, then every `interval`.
    /// Each refresh may run up to `tolerance` late, so macOS can batch wake-ups.
    struct RefreshSchedule: Equatable {
        let delay: TimeInterval
        let interval: TimeInterval
        let tolerance: TimeInterval
    }

    /// Fire this long after the countdown text changes, so a refreshed title
    /// already shows the new second or minute.
    static let boundaryLeeway: TimeInterval = 0.05

    /// With a hidden countdown, only VoiceOver needs a minute tick for the spoken value.
    /// Refreshes line up with the moments `CountdownFormatter` changes its text:
    /// with seconds shown it rounds to the nearest second, so half-way between two
    /// seconds; with seconds hidden it rounds up, so on each whole minute. Firing
    /// at any other phase lets a late timer skip or repeat a second.
    static func refreshSchedule(
        isActive: Bool,
        showCountdown: Bool,
        hideSeconds: Bool,
        remaining: TimeInterval?,
        voiceOver: Bool = false
    ) -> RefreshSchedule? {
        guard isActive, showCountdown || voiceOver, let remaining else { return nil }
        if hideSeconds || !showCountdown {
            // On a whole minute the text was only just reached; it lasts a full minute.
            let untilMinute = remaining.truncatingRemainder(dividingBy: 60)
            let delay = (untilMinute > 0 ? untilMinute : 60) + boundaryLeeway
            return RefreshSchedule(delay: delay, interval: 60, tolerance: 1)
        }
        // On a half second the text is about to change, so a delay of 0 is right.
        let untilHalfSecond = (remaining + 0.5).truncatingRemainder(dividingBy: 1)
        return RefreshSchedule(delay: untilHalfSecond + boundaryLeeway, interval: 1, tolerance: 0.1)
    }
}
