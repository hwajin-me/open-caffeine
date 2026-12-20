import Foundation

/// Text for the status block on the Updates tab.
enum UpdateStatusFormatter {
    static func status(readyVersion: String?, lastCheck: Date?) -> String {
        guard let readyVersion else { return lastChecked(lastCheck) }
        return "Version \(readyVersion) is ready to install"
    }

    static func lastChecked(_ date: Date?, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        guard let date else { return "Not checked for updates yet" }
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone)
        return "Last checked \(date.formatted(style))"
    }
}
