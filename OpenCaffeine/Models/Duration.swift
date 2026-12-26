import Foundation

enum CaffeineDuration: Equatable, Hashable, Codable {
    case forever
    case minutes(Int)
    case hours(Int)
    case custom(seconds: TimeInterval)

    var timeInterval: TimeInterval? {
        switch self {
        case .forever: return nil
        case .minutes(let minutes): return TimeInterval(minutes) * 60
        case .hours(let hours): return TimeInterval(hours) * 3600
        case .custom(let seconds): return seconds
        }
    }

    var displayName: String {
        switch self {
        case .forever: return "Forever"
        case .minutes(let minutes): return "\(minutes) min"
        case .hours(1): return "1 hour"
        case .hours(let hours): return "\(hours) hours"
        case .custom(let seconds):
            let minutes = Int(seconds / 60)
            return "Custom (\(minutes) min)"
        }
    }

    /// Compact label for the menu-panel duration chips (∞, 5m, 1h …).
    var chipLabel: String {
        switch self {
        case .forever: return "∞"
        case .minutes(let minutes): return "\(minutes)m"
        case .hours(let hours): return "\(hours)h"
        case .custom: return "···"
        }
    }

    /// The choices for a picker showing `current`, which may be a length typed in
    /// elsewhere; a picker shows nothing for a value it doesn't offer.
    static func choices(including current: CaffeineDuration) -> [CaffeineDuration] {
        standardPresets.contains(current) ? standardPresets : standardPresets + [current]
    }

    static let standardPresets: [CaffeineDuration] = [
        .forever,
        .minutes(5), .minutes(10), .minutes(15), .minutes(30), .minutes(45),
        .hours(1), .hours(2), .hours(4), .hours(6), .hours(12)
    ]
}

extension CaffeineDuration {
    /// From a stored length: `-1` (any negative) is Forever. A preset's length gives the
    /// preset itself, so a picker tagged with `standardPresets` finds it.
    init(seconds: Int) {
        if seconds < 0 {
            self = .forever
        } else if let preset = Self.standardPresets.first(where: { $0.timeInterval.map { Int($0) } == seconds }) {
            self = preset
        } else {
            // A damaged preference must not overflow the countdown's integer conversions.
            self = .custom(seconds: min(TimeInterval(seconds), CaffeineSession.maxLength))
        }
    }
}
