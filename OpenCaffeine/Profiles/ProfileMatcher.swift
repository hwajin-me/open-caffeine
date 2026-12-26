import Foundation

/// What this Mac's conditions are measured against, read at one moment.
struct ConditionContext: Equatable {
    var device: String
    /// `nil` when not on Wi-Fi, or when macOS won't tell the name without Location access.
    var network: String?
    var coordinate: Coordinate?
    var power: PowerStatus?
    /// The names of this user's running processes (`RunningProcesses`).
    var processes: Set<String> = []
    var date: Date
    /// The profile that the Open Caffeine filter of the Focus that is on names.
    var focusProfile: String?
    /// A monitor or AirPlay screen is in use. `nil` when not read.
    var externalDisplay: Bool?

    struct Coordinate: Equatable {
        var latitude: Double
        var longitude: Double
    }

    /// Equal but for the seconds.
    func isSame(as other: ConditionContext, includingTime: Bool = true) -> Bool {
        if includingTime,
           floor(date.timeIntervalSinceReferenceDate / 60) != floor(other.date.timeIntervalSinceReferenceDate / 60) {
            return false
        }
        var mine = self
        mine.date = other.date
        return mine == other
    }
}

/// Which readings a set of profiles needs, so that nothing else is read.
struct ConditionNeeds: OptionSet, Hashable {
    let rawValue: Int

    static let network = ConditionNeeds(rawValue: 1 << 0)
    static let location = ConditionNeeds(rawValue: 1 << 1)
    static let power = ConditionNeeds(rawValue: 1 << 2)
    static let processes = ConditionNeeds(rawValue: 1 << 3)
    static let displays = ConditionNeeds(rawValue: 1 << 4)

    static let schedule = ConditionNeeds(rawValue: 1 << 5)

    var requiresPolling: Bool { !isDisjoint(with: [.network, .power, .processes, .schedule]) }

    init(rawValue: Int) { self.rawValue = rawValue }

    init(_ profiles: [Profile]) {
        self = []
        for profile in profiles where profile.isEnabled {
            formUnion(ConditionNeeds(conditions: profile.conditions))
        }
    }

    init(conditions: [ProfileCondition]) {
        self = []
        for condition in conditions {
            switch condition.rule {
            case .wifi: insert(.network)
            case .location: insert(.location)
            case .power: insert(.power)
            case .process: insert(.processes)
            case .externalDisplay: insert(.displays)
            case .schedule: insert(.schedule)
            case .device, .focus, .unknown: break
            }
        }
    }
}

enum ProfileMatcher {
    /// The profile to use: the one picked by hand if it still exists, else the first
    /// enabled one whose conditions hold, else Default.
    static func active(in library: ProfileLibrary, selection: ProfileSelection, context: ConditionContext) -> String {
        if case .fixed(let id) = selection, library.settings(of: id) != nil { return id }
        return library.profiles.first { matches($0, context: context) }?.id ?? ProfileIDs.defaultID
    }

    /// A profile without conditions is never picked on its own.
    static func matches(_ profile: Profile, context: ConditionContext) -> Bool {
        guard profile.isEnabled, !profile.conditions.isEmpty else { return false }
        let results = profile.conditions.lazy.map { holds($0, for: profile.id, context: context) }
        switch profile.match {
        case .all: return results.allSatisfy { $0 }
        case .any: return results.contains(true)
        }
    }

    /// Whether `condition` of the profile `profile` holds. A condition about something
    /// that can't be read now (no location yet, say) holds only when negated.
    static func holds(_ condition: ProfileCondition, for profile: String, context: ConditionContext) -> Bool {
        guard let result = evaluate(condition.rule, for: profile, context: context) else { return false }
        return result != condition.negated
    }

    /// `nil` when the rule can't be told: an unknown one is false even when negated.
    private static func evaluate(_ rule: ProfileRule, for profile: String, context: ConditionContext) -> Bool? {
        switch rule {
        case .wifi(let networks):
            return context.network.map(networks.contains) ?? false
        case .location(let area):
            return context.coordinate.map { contains(area, $0) } ?? false
        case .device(let ids):
            return ids.contains(context.device)
        case .power(let rule):
            return context.power.map { holds(rule, power: $0) } ?? false
        case .process(let names):
            return names.contains { context.processes.contains($0) }
        case .schedule(let window):
            return contains(window, date: context.date)
        case .focus:
            return context.focusProfile == profile
        case .externalDisplay:
            return context.externalDisplay ?? false
        case .unknown:
            return nil
        }
    }

    static func contains(_ area: LocationArea, _ here: ConditionContext.Coordinate) -> Bool {
        area.isValid && distance(from: here, to: area) <= Double(area.radiusMeters)
    }

    static func holds(_ rule: PowerRule, power: PowerStatus) -> Bool {
        switch rule {
        case .onBattery: return power.onBattery
        case .onPowerAdapter: return !power.onBattery
        case .below(let percent): return power.batteryPercent < percent
        case .atLeast(let percent): return power.batteryPercent >= percent
        }
    }

    static func contains(_ window: ScheduleWindow, date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = parts.weekday, let hour = parts.hour, let minute = parts.minute else { return false }
        let now = hour * 60 + minute
        let start = window.startMinute, end = window.endMinute
        if start == end { return window.weekdays.contains(weekday) }  // the whole day
        if start < end { return window.weekdays.contains(weekday) && (start..<end).contains(now) }
        // Past midnight: the evening of a listed day, or the morning after one.
        let yesterday = weekday == 1 ? 7 : weekday - 1
        return (window.weekdays.contains(weekday) && now >= start)
            || (window.weekdays.contains(yesterday) && now < end)
    }

    /// Great-circle distance in meters.
    static func distance(from here: ConditionContext.Coordinate, to area: LocationArea) -> Double {
        let radius = 6_371_000.0
        let lat1 = here.latitude * .pi / 180, lat2 = area.latitude * .pi / 180
        let dLat = lat2 - lat1, dLon = (area.longitude - here.longitude) * .pi / 180
        let haversine = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * atan2(sqrt(haversine), sqrt(1 - haversine))
    }
}
