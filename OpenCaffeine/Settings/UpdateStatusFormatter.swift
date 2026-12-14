import Foundation

/// Text for the status block on the Updates tab.
enum UpdateStatusFormatter {
    static func lastChecked(_ date: Date?, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        guard let date else { return "Not checked for updates yet" }
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone)
        return "Last checked \(date.formatted(style))"
    }
}
