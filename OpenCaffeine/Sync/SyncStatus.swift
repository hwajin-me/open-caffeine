import Foundation

enum SyncStatus: Equatable {
    case off
    /// Turned on, but nothing has been read or written yet.
    case waiting
    /// - Parameter hotKeyRefused: The hot key in iCloud can't be used on this Mac.
    case synced(Date, hotKeyRefused: Bool = false)
    case problem(SyncProblem)

    /// The line under the switch in Settings. `nil` while sync is off.
    func text(
        now: Date = Date(), locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        switch self {
        case .off:
            return nil
        case .waiting:
            return "Waiting for iCloud Drive…"
        case .synced(let date, let hotKeyRefused):
            if hotKeyRefused {
                return """
                Synced, but macOS uses the hot key from your other Mac for something else here. \
                This Mac keeps its own.
                """
            }
            var calendar = Calendar.autoupdatingCurrent
            calendar.timeZone = timeZone
            var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone).hour().minute()
            if !calendar.isDate(date, inSameDayAs: now) { style = style.month(.abbreviated).day() }
            return "Last synced: \(date.formatted(style))"
        case .problem(let problem):
            return problem.text
        }
    }

    var isProblem: Bool {
        switch self {
        case .off, .waiting: return false
        case .synced(_, let hotKeyRefused): return hotKeyRefused
        case .problem: return true
        }
    }
}

extension SyncProblem {
    var text: String {
        switch self {
        case .driveOff:
            return "iCloud Drive is off. Turn it on in System Settings under your Apple Account, then iCloud."
        case .noAccess:
            return """
            Open Caffeine can't open iCloud Drive. Allow it in System Settings under Privacy & Security, \
            then Files & Folders.
            """
        case .notDownloaded:
            return "Waiting for iCloud to download your settings. Check that your Mac is online."
        case .newerVersion:
            return "The settings in iCloud are from a newer version. Update Open Caffeine on this Mac to sync."
        case .tooLarge:
            return """
            The settings file in iCloud Drive is too large. Delete the Open Caffeine folder there, then turn \
            sync off and on again.
            """
        case .failed(let reason):
            return "Couldn't sync your settings. \(reason)"
        }
    }
}
