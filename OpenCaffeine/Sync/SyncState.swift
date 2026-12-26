import Foundation

/// What this Mac remembers between syncs, kept in its own preferences.
///
/// A local change is found by comparing each setting with its value after the last
/// sync (`baselines`), not by listening for writes. So a value that sync itself just
/// applied is never mistaken for a change, and one made offline, or just before the
/// app quit, is still found later.
struct SyncState: Codable, Equatable {
    /// Random, made when sync is turned on. Says nothing about the Mac or its user.
    let origin: String
    /// The synced file as this Mac last knew it, plus changes not written yet. The
    /// file is made again from this if someone deletes it.
    private(set) var document = SyncDocument()
    /// Each setting's value on this Mac when it was last in step with `document`.
    private var baselines: [String: JSONValue] = [:]

    /// What `adopt` changed on this Mac.
    struct Adopted {
        var applied: [String: JSONValue] = [:]
        /// A setting kept its old value because the new one can't be used on this Mac.
        var refused = false
    }

    /// Sync was just turned on: what the settings are now is where changes start from.
    init(origin: String, settings: [SyncedSetting]) {
        self.origin = origin
        startTracking(settings)
    }

    /// Includes settings added by an app update.
    mutating func startTracking(_ settings: [SyncedSetting]) {
        for setting in settings where baselines[setting.key] == nil {
            baselines[setting.key] = setting.read()
        }
    }

    /// Notes the settings that were changed on this Mac since the last call.
    mutating func recordLocalChanges(_ settings: [SyncedSetting], now: Date) {
        for setting in settings {
            let raw = setting.read()
            guard raw != baselines[setting.key], let current = setting.validated(raw),
                  current != baselines[setting.key] else { continue }
            let key = setting.key
            document.entries[key] = SyncEntry.change(to: current, from: document.entries[key], origin: origin, now: now)
            baselines[setting.key] = current
        }
    }

    /// Changes an entry that isn't one of this Mac's settings, such as a profile's name.
    /// Returns whether that changed anything.
    @discardableResult
    mutating func set(_ key: String, to value: JSONValue, now: Date) -> Bool {
        guard document.entries[key]?.value != value else { return false }
        document.entries[key] = SyncEntry.change(to: value, from: document.entries[key], origin: origin, now: now)
        return true
    }

    /// Adds a value this Mac has, unless the file has one: an initial value, which any
    /// change beats.
    mutating func offer(_ key: String, _ value: JSONValue, now: Date) {
        guard document.entries[key] == nil else { return }
        document.entries[key] = SyncEntry(value: value, modified: SyncTimestamp(now), origin: origin, isInitial: true)
    }

    /// Takes in the file's contents and brings this Mac's settings in line with them.
    /// Settings the file doesn't have yet are added from this Mac, unless they are
    /// still at their default. Settings come in order, so a profiled one is read from the
    /// profile that the file just gave this Mac.
    @discardableResult
    mutating func adopt(_ remote: SyncDocument, settings: [SyncedSetting], now: Date) -> Adopted {
        var adopted = Adopted()
        recordLocalChanges(settings, now: now)
        document = remote.merged(with: document)
        for setting in settings {
            let key = setting.key
            var local = setting.read()
            if let value = document.entries[key]?.value {
                if value != local, let new = setting.validated(value), new != local {
                    if setting.write(new) { adopted.applied[key] = new } else { adopted.refused = true }
                    local = setting.read()  // a value that didn't stick isn't a new local edit
                }
            } else if setting.isCustomized(), let current = setting.validated(local) {
                offer(key, current, now: now)
            }
            baselines[key] = local
        }
        return adopted
    }
}

/// Keeps `SyncState` in the app's preferences.
struct SyncStateStore {
    static let key = "settingsSyncState"
    let defaults: UserDefaults

    func load() -> SyncState? {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) }
    }

    func save(_ state: SyncState?) {
        guard let state else { return defaults.removeObject(forKey: Self.key) }
        // Every write announces a preferences change, so skip the ones that aren't.
        guard state != load() else { return }
        defaults.set(try? JSONEncoder().encode(state), forKey: Self.key)
    }
}
