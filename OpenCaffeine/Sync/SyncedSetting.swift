import Foundation

/// One setting that syncs: its name in the file, and how to read, check and change it.
struct SyncedSetting {
    let key: String
    /// Whether this Mac has a value of its own rather than the default. A default
    /// isn't offered when sync is turned on, so it can't replace another Mac's choice.
    let isCustomized: () -> Bool
    let read: () -> JSONValue
    /// Only called with a result of `validated`. Returns whether this Mac can use the
    /// value; if not, the setting must stay as it was.
    let write: (JSONValue) -> Bool
    /// Checks a value from the file and returns it the way `read` would. `nil` if it
    /// makes no sense here: it is then ignored on this Mac but stays in the file, as a
    /// newer version may have written it.
    let validated: (JSONValue) -> JSONValue?
    /// The profile this Mac uses, for a setting that profiles keep apart. `nil` for one
    /// that every Mac shares.
    var profile: (() -> String)?

    /// The value on this Mac, or `nil` if it isn't one that can be shared.
    var current: JSONValue? { validated(read()) }

    /// Its name in the file, in the profile this Mac uses now.
    var fileKey: String { profile.map { SyncProfiles.key(key, in: $0()) } ?? key }

    /// The same setting, kept apart for each profile.
    func inProfile(_ profile: @escaping () -> String) -> SyncedSetting {
        var setting = self
        setting.profile = profile
        return setting
    }
}

extension SyncedSetting {
    /// Every setting that syncs. To add one, add a line here; nothing else changes.
    /// The name is its `UserDefaults` key. Never rename one: it is in users' files.
    ///
    /// These stay on each Mac, because they are about that Mac or that installation:
    /// start at login, start a session at launch, show in Dock, instruction message,
    /// lid mode, dimming idle displays (turning it on registers a system item; only its
    /// delay syncs), the update settings, and the sync switch itself.
    ///
    /// The profile this Mac uses comes first: `SyncState` reads the profiled settings
    /// from wherever it points. Those are about how a Mac is used; the look and the hot
    /// key are the user's, the same on every Mac.
    static func all(
        settings: AppSettings, defaults: UserDefaults, hotKey: HotKeyStoring, device: String = DeviceIdentity.current
    ) -> [SyncedSetting] {
        let table = SettingTable(settings: settings, defaults: defaults)
        let durations = CaffeineDuration.standardPresets.map { $0.timeInterval.map { Int($0) } ?? -1 }
        let profile = { [settings] in settings.syncProfile }
        return [
            .deviceProfile(device, settings: settings, defaults: defaults),
            table.choice("iconStyle", \.iconStyleRaw, of: MenuBarIconStyle.self),
            table.choice("appearanceMode", \.appearanceModeRaw, of: AppearanceMode.self),
            table.number("defaultDurationSeconds", \.defaultDurationSeconds, isValid: durations.contains)
                .inProfile(profile),
            table.toggle("showCountdown", \.showCountdown),
            table.toggle("hideCountdownSeconds", \.hideCountdownSeconds),
            table.toggle("keepDisplayAwake", \.keepDisplayAwake).inProfile(profile),
            table.number("sleepBelowBatteryPercent", \.sleepBelowBatteryPercent, isValid: (0...50).contains)
                .inProfile(profile),
            table.number("dimDelayMinutes", \.dimDelayMinutes) { DimDelay(rawValue: $0) != nil }.inProfile(profile),
            .hotKey("hotKey", in: hotKey)
        ]
    }

    /// Which profile `device` uses. Only that Mac changes it, but it is in the file so
    /// that a Mac set up again finds its profile there. `SettingsSync` also adds it once
    /// profiles are in use, so that every Mac shows up in Settings.
    static func deviceProfile(_ device: String, settings: AppSettings, defaults: UserDefaults) -> SyncedSetting {
        SyncedSetting(
            key: SyncProfiles.profileKey(of: device),
            isCustomized: { defaults.object(forKey: AppSettings.syncProfileKey) != nil },
            read: { .string(settings.syncProfile) },
            write: { value in
                if let profile = value.stringValue { settings.syncProfile = profile }
                return true
            },
            validated: { value in
                value.stringValue.flatMap { $0 == SyncProfiles.shared || SyncProfiles.isValidID($0) ? value : nil }
            }
        )
    }

    static func hotKey(_ key: String, in store: HotKeyStoring) -> SyncedSetting {
        SyncedSetting(
            key: key,
            isCustomized: { store.hotKey() != nil },
            read: { store.hotKey()?.json ?? .null },
            write: { store.setHotKey(SyncedHotKey(json: $0)) },
            validated: { $0 == .null ? .null : SyncedHotKey(json: $0)?.json }
        )
    }
}

/// Builds the table's rows for settings kept in `AppSettings`.
struct SettingTable {
    let settings: AppSettings
    let defaults: UserDefaults

    func toggle(_ key: String, _ path: ReferenceWritableKeyPath<AppSettings, Bool>) -> SyncedSetting {
        row(key, path, json: JSONValue.bool, value: \.boolValue) { _ in true }
    }

    func number(
        _ key: String, _ path: ReferenceWritableKeyPath<AppSettings, Int>, isValid: @escaping (Int) -> Bool
    ) -> SyncedSetting {
        row(key, path, json: JSONValue.int, value: \.intValue, isValid: isValid)
    }

    /// A setting stored as the raw value of `type`.
    func choice<Choice: RawRepresentable>(
        _ key: String, _ path: ReferenceWritableKeyPath<AppSettings, String>, of type: Choice.Type
    ) -> SyncedSetting where Choice.RawValue == String {
        row(key, path, json: JSONValue.string, value: \.stringValue) { Choice(rawValue: $0) != nil }
    }

    private func row<Value>(
        _ key: String,
        _ path: ReferenceWritableKeyPath<AppSettings, Value>,
        json: @escaping (Value) -> JSONValue,
        value: @escaping (JSONValue) -> Value?,
        isValid: @escaping (Value) -> Bool
    ) -> SyncedSetting {
        SyncedSetting(
            key: key,
            isCustomized: { [defaults] in defaults.object(forKey: key) != nil },
            read: { [settings] in json(settings[keyPath: path]) },
            write: { [settings] in
                if let new = value($0) { settings[keyPath: path] = new }
                return true
            },
            validated: { value($0).flatMap { isValid($0) ? json($0) : nil } }
        )
    }
}
