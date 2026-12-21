import CryptoKit
import Foundation
import IOKit
import SystemConfiguration

/// Profiles let Macs that are used differently keep different settings: say a Mac that
/// stays shut on a desk and one that travels. Each Mac, known by its device ID, uses one
/// profile. Kept in the synced file as ordinary entries, so older versions keep them:
///
///     "defaultDurationSeconds"                   the Shared profile, as before
///     "profiles/<profile>/name"                  a profile's name; `null` once deleted
///     "profiles/<profile>/defaultDurationSeconds"
///     "devices/<device>/profile"                 the profile a Mac uses; "" is Shared
///     "devices/<device>/name"                    the Mac's name, to show in Settings
///
/// Older versions read only the Shared entries, so for them every Mac is on Shared.
enum SyncProfiles {
    /// The profile every Mac uses until it picks another.
    static let shared = ""
    static let maxNameLength = 40

    /// Where a profile keeps a setting.
    static func key(_ setting: String, in profile: String) -> String {
        profile == shared ? setting : "profiles/\(profile)/\(setting)"
    }

    static func nameKey(of profile: String) -> String { "profiles/\(profile)/name" }
    static func profileKey(of device: String) -> String { "devices/\(device)/profile" }
    static func deviceNameKey(of device: String) -> String { "devices/\(device)/name" }

    /// An ID made here or by `newID`: lowercase letters and digits. Keeps a damaged file
    /// from making keys with slashes in them.
    static func isValidID(_ id: String) -> Bool {
        (1...32).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
    }

    static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    /// Trims a name typed by the user; `nil` if nothing is left.
    static func cleanName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maxNameLength))
    }
}

struct SyncProfile: Equatable, Identifiable {
    let id: String
    let name: String
}

struct SyncDevice: Equatable, Identifiable {
    let id: String
    let name: String
    let profile: String
}

extension SyncDocument {
    /// The profiles that weren't deleted, by name.
    var profiles: [SyncProfile] {
        catalog(prefix: "profiles/", field: "name").compactMap { id, value in
            guard let name = value.stringValue.flatMap(SyncProfiles.cleanName) else { return nil }
            return SyncProfile(id: id, name: name)
        }.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    /// Whether `profile` was deleted on some Mac. A profile with no name yet isn't: its
    /// name may still be on the way.
    func isDeleted(_ profile: String) -> Bool {
        profile != SyncProfiles.shared && entries[SyncProfiles.nameKey(of: profile)]?.value == .null
    }

    /// Every Mac that has synced, by name.
    var devices: [SyncDevice] {
        catalog(prefix: "devices/", field: "profile").compactMap { id, value in
            guard let profile = value.stringValue else { return nil }
            let name = entries[SyncProfiles.deviceNameKey(of: id)]?.value?.stringValue ?? "Mac"
            return SyncDevice(id: id, name: name, profile: profile)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// `<prefix><id>/<field>` entries with a readable value, by ID.
    private func catalog(prefix: String, field: String) -> [(String, JSONValue)] {
        let suffix = "/" + field
        return entries.compactMap { key, entry in
            guard key.hasPrefix(prefix), key.hasSuffix(suffix), let value = entry.value else { return nil }
            let id = String(key.dropFirst(prefix.count).dropLast(suffix.count))
            return SyncProfiles.isValidID(id) ? (id, value) : nil
        }
    }
}

/// Who this Mac is in the synced file.
enum DeviceIdentity {
    /// The same on every launch and after a reinstall, so a Mac finds its profile again.
    /// Made from the hardware's UUID, hashed so the file doesn't reveal it. Not kept in
    /// preferences: Migration Assistant copies those to the new Mac.
    static let current = id(hardware: hardwareID(), defaults: .standard)

    static func id(hardware: String?, defaults: UserDefaults) -> String {
        hardware.map(hashed) ?? fallbackID(defaults: defaults)
    }

    /// The name in Sharing settings. Doesn't wait for the network, unlike `Host`.
    static func computerName(_ name: String? = SCDynamicStoreCopyComputerName(nil, nil) as String?) -> String {
        SyncProfiles.cleanName(name ?? "") ?? "Mac"
    }

    static func hashed(_ hardwareID: String) -> String {
        let digest = SHA256.hash(data: Data("open-caffeine.device.\(hardwareID)".utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private static func hardwareID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? String
    }

    /// Only if IOKit has no UUID, which shouldn't happen.
    private static func fallbackID(defaults: UserDefaults) -> String {
        let key = "syncDeviceID"
        if let saved = defaults.string(forKey: key), SyncProfiles.isValidID(saved) { return saved }
        let id = SyncProfiles.newID() + SyncProfiles.newID()
        defaults.set(id, forKey: key)
        return id
    }
}
