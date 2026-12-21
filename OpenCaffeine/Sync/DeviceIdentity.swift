import CryptoKit
import Foundation
import IOKit
import SystemConfiguration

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
