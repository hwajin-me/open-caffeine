import Foundation

/// Words the Profiles tab shows, kept apart from the views so they can be tested.
enum ProfileText {
    /// Command-line agents people keep a Mac awake for, by the name their process runs as.
    static let agentPresets: [(title: String, process: String)] = [
        ("Claude Code", "claude"),
        ("Codex", "codex"),
        ("Antigravity (agy)", "agy"),
        ("oh-my-pi (omp)", "omp"),
        ("Gemini CLI", "gemini"),
        ("Cursor Agent", "cursor-agent"),
        ("OpenCode", "opencode"),
        ("Aider", "aider"),
    ]

    static let dimDelayPresets = [15, 30, 60, 120, 300, 600, 1800]

    /// "45 seconds", "1 minute", "2 min 30 s".
    static func delay(_ seconds: Int) -> String {
        let minutes = seconds / 60, rest = seconds % 60
        switch (minutes, rest) {
        case (0, _): return seconds == 1 ? "1 second" : "\(seconds) seconds"
        case (_, 0): return minutes == 1 ? "1 minute" : "\(minutes) minutes"
        default: return "\(minutes) min \(rest) s"
        }
    }

    /// Splits what was typed into a list: by comma, trimmed, without blanks or repeats.
    static func list(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func text(_ list: [String]) -> String { list.joined(separator: ", ") }

    /// "09:30".
    static func time(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    /// "Mon–Fri", "Weekends", "Every day", or the days one by one.
    static func days(_ weekdays: Set<Int>, symbols: [String] = Calendar.current.shortWeekdaySymbols) -> String {
        switch weekdays {
        case Set(1...7): return "Every day"
        case [2, 3, 4, 5, 6]: return "\(symbols[1])–\(symbols[5])"
        case [1, 7]: return "Weekends"
        case []: return "No days"
        default:
            // Monday first, as in most calendars people use for work weeks.
            return [2, 3, 4, 5, 6, 7, 1].filter(weekdays.contains).map { symbols[$0 - 1] }.joined(separator: ", ")
        }
    }

    /// One line for a condition, e.g. "Wi-Fi is Office" or "Running Process is not claude".
    static func describe(_ condition: ProfileCondition, macName: (String) -> String) -> String {
        let verb = condition.negated ? "is not" : "is"
        switch condition.rule {
        case .wifi(let networks):
            return "Wi-Fi \(verb) \(orList(networks))"
        case .location(let area):
            let place = area.name.isEmpty ? "a place" : area.name
            return condition.negated ? "Not near \(place)" : "Near \(place)"
        case .device(let ids):
            return "Mac \(verb) \(orList(ids.map(macName)))"
        case .power(let rule):
            return power(rule, negated: condition.negated)
        case .process(let names):
            return condition.negated
                ? "None of \(orList(names)) running" : "\(orList(names)) running"
        case .schedule(let window):
            let span = "\(days(window.weekdays)) \(time(window.startMinute))–\(time(window.endMinute))"
            return condition.negated ? "Outside \(span)" : span
        case .focus:
            return condition.negated ? "Its Focus is off" : "Its Focus is on"
        case .externalDisplay:
            return condition.negated ? "No external monitor" : "External monitor in use"
        case .unknown:
            return "A condition from a newer version"
        }
    }

    /// The conditions of a profile in one line, for its row in the list.
    static func summary(of profile: Profile, macName: (String) -> String) -> String {
        guard profile.isEnabled else { return "Off" }
        guard !profile.conditions.isEmpty else { return "No conditions: used only when picked" }
        let joiner = profile.match == .all ? " and " : " or "
        return profile.conditions.map { describe($0, macName: macName) }.joined(separator: joiner)
    }

    private static func power(_ rule: PowerRule, negated: Bool) -> String {
        switch (rule, negated) {
        case (.onBattery, false), (.onPowerAdapter, true): return "On battery"
        case (.onBattery, true), (.onPowerAdapter, false): return "On power adapter"
        case (.below(let percent), false): return "Battery below \(percent)%"
        case (.below(let percent), true): return "Battery at \(percent)% or more"
        case (.atLeast(let percent), false): return "Battery at \(percent)% or more"
        case (.atLeast(let percent), true): return "Battery below \(percent)%"
        }
    }

    private static func orList(_ items: [String]) -> String {
        items.isEmpty ? "(none)" : items.formatted(.list(type: .or))
    }
}
