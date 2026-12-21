import Foundation

/// The real `RelockPreference`: system glue, so it lives with the helper, untested.
/// The domain the agent reads; for any user it is `/Library/Preferences/com.apple.RemoteManagement.plist`,
/// the same file `sudo defaults write /Library/Preferences/com.apple.RemoteManagement` writes.
struct RemoteManagementRelockPreference: RelockPreference {
    static let domain = "com.apple.RemoteManagement" as CFString
    static let key = "RestoreMachineState" as CFString

    var value: Bool? {
        CFPreferencesSynchronize(Self.domain, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
        return CFPreferencesCopyValue(Self.key, Self.domain, kCFPreferencesAnyUser, kCFPreferencesCurrentHost) as? Bool
    }

    func set(_ value: Bool?) -> Bool {
        let stored = value.map { $0 as CFBoolean as CFPropertyList }
        CFPreferencesSetValue(Self.key, stored, Self.domain, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
        return CFPreferencesSynchronize(Self.domain, kCFPreferencesAnyUser, kCFPreferencesCurrentHost)
            && self.value == value
    }
}
