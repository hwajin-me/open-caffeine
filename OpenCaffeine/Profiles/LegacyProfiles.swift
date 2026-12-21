import Foundation

/// Brings over the sync profiles of versions before 1.8, where each Mac was put on a
/// profile by hand. That becomes a "Mac" condition, so every Mac keeps its profile.
enum LegacyProfiles {
    /// The key of the profile library in the synced file.
    static let libraryKey = "profileLibrary"

    /// `nil` when the file has no old profiles, or already has a library.
    static func library(from document: SyncDocument, local: ProfileSettings) -> ProfileLibrary? {
        guard document.entries[libraryKey]?.value == nil else { return nil }
        let old = document.profiles
        guard !old.isEmpty else { return nil }
        let devices = document.devices
        let profiles = old.map { profile -> Profile in
            var imported = Profile(
                id: profile.id, name: profile.name, settings: settings(in: profile.id, of: document, local: local)
            )
            let macs = devices.filter { $0.profile == profile.id }.map(\.id)
            if !macs.isEmpty {
                imported.conditions = [ProfileCondition(rule: .device(ids: macs))]
            }
            return imported
        }
        return ProfileLibrary(
            defaultSettings: settings(in: SyncProfiles.shared, of: document, local: local), profiles: profiles
        )
    }

    /// Lid mode and dimming didn't sync then, so they are this Mac's.
    private static func settings(
        in profile: String, of document: SyncDocument, local: ProfileSettings
    ) -> ProfileSettings {
        func value(_ key: String) -> JSONValue? { document.entries[SyncProfiles.key(key, in: profile)]?.value }
        var settings = local
        if let keep = value("keepDisplayAwake")?.boolValue { settings.keepDisplayAwake = keep }
        if let seconds = value("defaultDurationSeconds")?.intValue { settings.defaultDurationSeconds = seconds }
        if let minutes = value("dimDelayMinutes")?.intValue, DimDelay(rawValue: minutes) != nil {
            settings.dimDelaySeconds = minutes * 60
        }
        return settings
    }
}
