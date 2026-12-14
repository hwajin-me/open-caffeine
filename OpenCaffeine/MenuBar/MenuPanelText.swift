import Foundation

/// The words the menu panel shows for its state.
enum MenuPanelText {
    static func headline(for state: SessionState, now: Date, hideSeconds: Bool) -> String {
        guard state.isActive else { return "Idle" }
        return CountdownFormatter.string(remaining: state.remaining(now: now), hideSeconds: hideSeconds)
    }

    static func detail(
        for state: SessionState, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        guard case .active(let duration, let startedAt) = state else { return "Click the cup to stay awake" }
        guard let length = duration.timeInterval else { return "Awake with no time limit" }
        let end = startedAt.addingTimeInterval(length)
        let time = end.formatted(style(.dateTime.hour().minute(), calendar, locale))
        // Midnight to midnight; rounded, as a daylight saving change makes a day 23 or 25 hours.
        let sinceToday = calendar.startOfDay(for: end).timeIntervalSince(calendar.startOfDay(for: now))
        switch Int((sinceToday / 86_400).rounded()) {
        case ...0: return "Awake until \(time)"
        case 1: return "Awake until tomorrow, \(time)"
        case 2...6: return "Awake until \(end.formatted(style(.dateTime.weekday(.wide), calendar, locale))), \(time)"
        // A week ahead has the same weekday as today.
        default: return "Awake until \(end.formatted(style(.dateTime.month().day(), calendar, locale))), \(time)"
        }
    }

    private static func style(
        _ style: Date.FormatStyle, _ calendar: Calendar, _ locale: Locale
    ) -> Date.FormatStyle {
        var style = style
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        style.locale = locale
        return style
    }

    /// `LidSleepState.caption` in one short line, so it fits under the switch without
    /// making the panel taller. The full text is the tooltip and VoiceOver's hint.
    static func lidNote(for state: LidSleepState) -> String? {
        switch state {
        case .off, .active: return nil
        case .needsApproval: return "Allow in System Settings…"
        case .paused(.lowBattery): return "Paused: battery below \(LidSleepPolicy.minimumBatteryPercent)%"
        case .paused(.tooHot): return "Paused: your Mac is too hot"
        case .unavailable: return "Not working: the lid still sleeps your Mac"
        case .restoreFailed: return "Turning sleep back on…"
        }
    }
}
