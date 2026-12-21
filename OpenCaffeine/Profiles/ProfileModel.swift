import Foundation

/// What a profile changes. These are the settings that differ between ways of using a
/// Mac; the rest are the same whatever the profile.
struct ProfileSettings: Codable, Equatable {
    static let dimDelayRange = 5...3600

    var keepDisplayAwake = true
    var dimDisplaysWhenIdle = false
    var dimDelaySeconds = 300
    /// `-1` means Forever.
    var defaultDurationSeconds = -1
    var stayAwakeWithLidClosed = false
    /// With the lid shut and no other screen, the display is darkened rather than turned
    /// off, so the Mac doesn't lock.
    var keepUnlockedWithLidClosed = false

    init() {}

    init(
        keepDisplayAwake: Bool, dimDisplaysWhenIdle: Bool, dimDelaySeconds: Int,
        defaultDurationSeconds: Int, stayAwakeWithLidClosed: Bool, keepUnlockedWithLidClosed: Bool = false
    ) {
        self.keepDisplayAwake = keepDisplayAwake
        self.dimDisplaysWhenIdle = dimDisplaysWhenIdle
        self.dimDelaySeconds = Self.clampedDelay(dimDelaySeconds)
        self.defaultDurationSeconds = defaultDurationSeconds
        self.stayAwakeWithLidClosed = stayAwakeWithLidClosed
        self.keepUnlockedWithLidClosed = keepUnlockedWithLidClosed
    }

    /// Fields a newer or older version left out keep their defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ProfileSettings()
        keepDisplayAwake = try container.decodeIfPresent(Bool.self, forKey: .keepDisplayAwake)
            ?? fallback.keepDisplayAwake
        dimDisplaysWhenIdle = try container.decodeIfPresent(Bool.self, forKey: .dimDisplaysWhenIdle)
            ?? fallback.dimDisplaysWhenIdle
        dimDelaySeconds = Self.clampedDelay(
            try container.decodeIfPresent(Int.self, forKey: .dimDelaySeconds) ?? fallback.dimDelaySeconds
        )
        let duration = try container.decodeIfPresent(Int.self, forKey: .defaultDurationSeconds)
        defaultDurationSeconds = duration.map { $0 < 0 ? -1 : max($0, 60) } ?? fallback.defaultDurationSeconds
        stayAwakeWithLidClosed = try container.decodeIfPresent(Bool.self, forKey: .stayAwakeWithLidClosed)
            ?? fallback.stayAwakeWithLidClosed
        // Missing from 1.8.0's profiles: locking is the safe side.
        keepUnlockedWithLidClosed = try container.decodeIfPresent(Bool.self, forKey: .keepUnlockedWithLidClosed)
            ?? fallback.keepUnlockedWithLidClosed
    }

    static func clampedDelay(_ seconds: Int) -> Int {
        min(max(seconds, dimDelayRange.lowerBound), dimDelayRange.upperBound)
    }
}

/// Whether a profile needs every condition to hold, or one of them.
enum ProfileMatch: String, Codable, CaseIterable {
    case all, any
}

/// One condition of a profile. `negated` turns "is" into "is not".
struct ProfileCondition: Codable, Equatable, Identifiable {
    var id: String
    var negated: Bool
    var rule: ProfileRule

    init(id: String = ProfileIDs.newID(), negated: Bool = false, rule: ProfileRule) {
        self.id = id
        self.negated = negated
        self.rule = rule
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ProfileIDs.newID()
        negated = try container.decodeIfPresent(Bool.self, forKey: .negated) ?? false
        // A damaged rule stays as it was rather than losing the whole profile list.
        if let rule = try? container.decode(ProfileRule.self, forKey: .rule) {
            self.rule = rule
        } else {
            rule = .unknown(try container.decodeIfPresent(JSONValue.self, forKey: .rule) ?? .null)
        }
    }
}

/// A circle on the map.
struct LocationArea: Codable, Equatable {
    static let radiusRange = 50...50_000

    var name: String
    var latitude: Double
    var longitude: Double
    var radiusMeters: Int

    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && Self.radiusRange.contains(radiusMeters)
    }
}

enum PowerRule: Equatable {
    case onBattery
    case onPowerAdapter
    case below(percent: Int)
    case atLeast(percent: Int)

    /// As in the file: a name, and a percentage for the two that need one.
    init?(name: String, percent: Int?) {
        let percent = percent.map { min(max($0, 0), 100) }
        switch name {
        case "battery": self = .onBattery
        case "adapter": self = .onPowerAdapter
        case "below": self = .below(percent: percent ?? 20)
        case "atLeast": self = .atLeast(percent: percent ?? 80)
        default: return nil
        }
    }

    var name: String {
        switch self {
        case .onBattery: return "battery"
        case .onPowerAdapter: return "adapter"
        case .below: return "below"
        case .atLeast: return "atLeast"
        }
    }

    var percent: Int? {
        switch self {
        case .onBattery, .onPowerAdapter: return nil
        case .below(let percent), .atLeast(let percent): return percent
        }
    }
}

/// Days are `Calendar` weekdays, 1 for Sunday to 7 for Saturday. Times are minutes since
/// midnight; a window whose end comes before its start runs past midnight, and belongs to
/// the day it starts on.
struct ScheduleWindow: Codable, Equatable {
    var weekdays: Set<Int>
    var startMinute: Int
    var endMinute: Int

    static let workdays = ScheduleWindow(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 18 * 60)

    private enum CodingKeys: String, CodingKey {
        case weekdays, startMinute, endMinute
    }

    init(weekdays: Set<Int>, startMinute: Int, endMinute: Int) {
        self.weekdays = weekdays
        self.startMinute = startMinute
        self.endMinute = endMinute
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        weekdays = Set(try container.decode([Int].self, forKey: .weekdays).filter((1...7).contains))
        startMinute = min(max(try container.decode(Int.self, forKey: .startMinute), 0), 1439)
        endMinute = min(max(try container.decode(Int.self, forKey: .endMinute), 0), 1439)
    }

    /// Days in order: every Mac must write the same text for the same window, or they
    /// would keep rewriting the synced file.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(weekdays.sorted(), forKey: .weekdays)
        try container.encode(startMinute, forKey: .startMinute)
        try container.encode(endMinute, forKey: .endMinute)
    }
}

/// What a condition looks at. `unknown` is one written by a newer version: it never
/// matches here, and is kept as it was.
enum ProfileRule: Equatable {
    case wifi(networks: [String])
    case location(LocationArea)
    case device(ids: [String])
    case power(PowerRule)
    case process(names: [String])
    case schedule(ScheduleWindow)
    case focus
    /// A monitor or AirPlay screen is in use (`LidMonitor.externalDisplayInUse`).
    case externalDisplay
    case unknown(JSONValue)

    var networks: [String]? { if case .wifi(let value) = self { value } else { nil } }
    var area: LocationArea? { if case .location(let value) = self { value } else { nil } }
    var deviceIDs: [String]? { if case .device(let value) = self { value } else { nil } }
    var powerRule: PowerRule? { if case .power(let value) = self { value } else { nil } }
    var processNames: [String]? { if case .process(let value) = self { value } else { nil } }
    var window: ScheduleWindow? { if case .schedule(let value) = self { value } else { nil } }

    var kind: ProfileRuleKind? {
        switch self {
        case .wifi: return .wifi
        case .location: return .location
        case .device: return .device
        case .power: return .power
        case .process: return .process
        case .schedule: return .schedule
        case .focus: return .focus
        case .externalDisplay: return .display
        case .unknown: return nil
        }
    }
}

enum ProfileRuleKind: String, CaseIterable, Identifiable {
    case wifi, location, device, display, power, process, schedule, focus

    var id: Self { self }

    var title: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .location: return "Location"
        case .device: return "Mac"
        case .display: return "External Monitor"
        case .power: return "Battery"
        case .process: return "Running Process"
        case .schedule: return "Schedule"
        case .focus: return "Focus"
        }
    }

    var systemImage: String {
        switch self {
        case .wifi: return "wifi"
        case .location: return "location"
        case .device: return "laptopcomputer"
        case .display: return "display"
        case .power: return "battery.75percent"
        case .process: return "terminal"
        case .schedule: return "calendar.badge.clock"
        case .focus: return "moon"
        }
    }

    /// A new condition of this kind, filled in with what this Mac knows now.
    func newRule(device: String, network: String?) -> ProfileRule {
        switch self {
        case .wifi: return .wifi(networks: network.map { [$0] } ?? [])
        case .location: return .location(LocationArea(name: "", latitude: 0, longitude: 0, radiusMeters: 200))
        case .device: return .device(ids: [device])
        case .display: return .externalDisplay
        case .power: return .power(.onBattery)
        case .process: return .process(names: [])
        case .schedule: return .schedule(.workdays)
        case .focus: return .focus
        }
    }
}

extension ProfileRule: Codable {
    private enum Keys: String, CodingKey {
        case type, networks, area, ids, power, percent, names, schedule
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        let type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        switch ProfileRuleKind(rawValue: type) {
        case .wifi: self = .wifi(networks: try container.decode([String].self, forKey: .networks))
        case .location: self = .location(try container.decode(LocationArea.self, forKey: .area))
        case .device: self = .device(ids: try container.decode([String].self, forKey: .ids))
        case .power:
            let percent = try container.decodeIfPresent(Int.self, forKey: .percent)
            let rule = PowerRule(name: try container.decode(String.self, forKey: .power), percent: percent)
            self = try rule.map { .power($0) } ?? .unknown(JSONValue(from: decoder))
        case .process: self = .process(names: try container.decode([String].self, forKey: .names))
        case .schedule: self = .schedule(try container.decode(ScheduleWindow.self, forKey: .schedule))
        case .focus: self = .focus
        case .display: self = .externalDisplay
        case nil: self = .unknown(try JSONValue(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        if case .unknown(let value) = self {
            try value.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(kind?.rawValue, forKey: .type)
        switch self {
        case .wifi(let networks): try container.encode(networks, forKey: .networks)
        case .location(let area): try container.encode(area, forKey: .area)
        case .device(let ids): try container.encode(ids, forKey: .ids)
        case .power(let rule):
            try container.encode(rule.name, forKey: .power)
            try container.encodeIfPresent(rule.percent, forKey: .percent)
        case .process(let names): try container.encode(names, forKey: .names)
        case .schedule(let window): try container.encode(window, forKey: .schedule)
        case .focus, .externalDisplay, .unknown: break
        }
    }
}

struct Profile: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// A profile that is off is never picked by its conditions, only by hand.
    var isEnabled = true
    var match = ProfileMatch.all
    var conditions: [ProfileCondition] = []
    var settings: ProfileSettings

    init(id: String = ProfileIDs.newID(), name: String, settings: ProfileSettings) {
        self.id = id
        self.name = name
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        match = (try? container.decodeIfPresent(ProfileMatch.self, forKey: .match)) ?? .all
        conditions = try container.decodeIfPresent([ProfileCondition].self, forKey: .conditions) ?? []
        settings = try container.decodeIfPresent(ProfileSettings.self, forKey: .settings) ?? ProfileSettings()
    }
}

/// Every profile, in the order they are tried. The first enabled profile whose conditions
/// hold is used; when none does, `defaultSettings` are.
struct ProfileLibrary: Codable, Equatable {
    var defaultSettings: ProfileSettings
    var profiles: [Profile] = []

    init(defaultSettings: ProfileSettings, profiles: [Profile] = []) {
        self.defaultSettings = defaultSettings
        self.profiles = profiles
    }

    /// Drops what a damaged file could hold: bad IDs, blank or repeated names.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Required: what lacks it is some other object, such as a hot key.
        defaultSettings = try container.decode(ProfileSettings.self, forKey: .defaultSettings)
        let decoded = (try container.decodeIfPresent([Lossy<Profile>].self, forKey: .profiles) ?? [])
            .compactMap(\.value)
        var seen = Set<String>()
        profiles = decoded.compactMap { profile in
            guard ProfileIDs.isValid(profile.id), profile.id != ProfileIDs.defaultID,
                  let name = SyncProfiles.cleanName(profile.name), seen.insert(profile.id).inserted else { return nil }
            var profile = profile
            profile.name = name
            return profile
        }
    }

    func settings(of id: String) -> ProfileSettings? {
        id == ProfileIDs.defaultID ? defaultSettings : profiles.first { $0.id == id }?.settings
    }

    func name(of id: String) -> String? {
        id == ProfileIDs.defaultID ? "Default" : profiles.first { $0.id == id }?.name
    }

    mutating func setSettings(_ settings: ProfileSettings, of id: String) {
        if id == ProfileIDs.defaultID {
            defaultSettings = settings
        } else if let index = profiles.firstIndex(where: { $0.id == id }) {
            profiles[index].settings = settings
        }
    }

    /// As it goes into the synced file and into preferences.
    var json: JSONValue? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    init?(json: JSONValue) {
        guard let data = try? JSONEncoder().encode(json),
              let library = try? JSONDecoder().decode(ProfileLibrary.self, from: data) else { return nil }
        self = library
    }

    init?(text: String) {
        guard !text.isEmpty, let data = text.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        self.init(json: json)
    }

    /// `null` only if it can't be written, as with a coordinate that isn't a number.
    var jsonOrNull: JSONValue { json ?? .null }

    var text: String { json.map(\.canonicalText) ?? "" }
}
