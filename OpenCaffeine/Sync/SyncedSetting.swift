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
    /// The value on this Mac, or `nil` if it isn't one that can be shared.
    var current: JSONValue? { validated(read()) }

}

extension SyncedSetting {
    /// Every setting that syncs. To add one, add a line here; nothing else changes.
    /// The name is its `UserDefaults` key. Never rename one: it is in users' files.
    ///
    /// These stay on each Mac, because they are about that Mac or that installation:
    /// start at login, start a session at launch, show in Dock, instruction message,
    /// the update settings, how this Mac picks its profile, and the sync switch itself.
    ///
    /// The settings a profile changes travel inside the profile library, every profile
    /// at once, Default included. Versions before 1.8 kept them as entries of their own,
    /// which this version leaves alone (`LegacyProfiles` reads them once).
    static func all(settings: AppSettings, defaults: UserDefaults, hotKey: HotKeyStoring) -> [SyncedSetting] {
        let table = SettingTable(settings: settings, defaults: defaults)
        return [
            .profileLibrary(settings: settings, defaults: defaults),
            table.choice("iconStyle", \.iconStyleRaw, of: MenuBarIconStyle.self),
            table.choice("appearanceMode", \.appearanceModeRaw, of: AppearanceMode.self),
            table.toggle("showCountdown", \.showCountdown),
            table.toggle("hideCountdownSeconds", \.hideCountdownSeconds),
            table.number("sleepBelowBatteryPercent", \.sleepBelowBatteryPercent, isValid: (0...50).contains),
            .hotKey("hotKey", in: hotKey)
        ]
    }

    /// Every profile, with its conditions and settings, as one value: a profile is
    /// edited as a whole, and rarely on two Macs at once.
    static func profileLibrary(settings: AppSettings, defaults: UserDefaults) -> SyncedSetting {
        // Reuse only the last valid library. The fallback follows live settings.
        var cached: (text: String, value: JSONValue)?
        return SyncedSetting(
            key: LegacyProfiles.libraryKey,
            isCustomized: { defaults.object(forKey: AppSettings.profileLibraryKey) != nil },
            // Before any profile is made, Default is the settings as they are.
            read: {
                let text = settings.profileLibrary
                if let cached, cached.text == text { return cached.value }
                guard let library = ProfileLibrary(text: text) else {
                    cached = nil
                    return ProfileLibrary(defaultSettings: settings.profileSettings).jsonOrNull
                }
                let value = library.jsonOrNull
                cached = (text, value)
                return value
            },
            write: { value in
                if let library = ProfileLibrary(json: value) { settings.profileLibrary = library.text }
                return true
            },
            validated: { ProfileLibrary(json: $0)?.json }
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
