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
            guard let current = setting.current, current != baselines[setting.key] else { continue }
            document.entries[setting.key] = SyncEntry.change(
                to: current, from: document.entries[setting.key], origin: origin, now: now
            )
            baselines[setting.key] = current
        }
    }

    /// Takes in the file's contents and brings this Mac's settings in line with them.
    /// Settings the file doesn't have yet are added from this Mac, unless they are
    /// still at their default.
    @discardableResult
    mutating func adopt(_ remote: SyncDocument, settings: [SyncedSetting], now: Date) -> Adopted {
        var adopted = Adopted()
        recordLocalChanges(settings, now: now)
        document = remote.merged(with: document)
        for setting in settings {
            if let value = document.entries[setting.key]?.value {
                if let new = setting.validated(value), new != setting.read() {
                    if setting.write(new) { adopted.applied[setting.key] = new } else { adopted.refused = true }
                }
            } else if let current = setting.current, setting.isCustomized() {
                document.entries[setting.key] = SyncEntry(
                    value: current, modified: SyncTimestamp(now), origin: origin, isInitial: true
                )
            }
            // Read back, so a value that didn't stick isn't taken for a change here.
            baselines[setting.key] = setting.read()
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
