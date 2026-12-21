import Foundation

/// The real `RelockPreference`: system glue, so it lives with the helper, untested.
struct RemoteManagementRelockPreference: RelockPreference {
    static let domain = "com.apple.RemoteManagement" as CFString
    static let key = "RestoreMachineState" as CFString

    var value: Bool? {
        // The agent reads the current-host domain; `defaults` writes the any-host one.
        for host in [kCFPreferencesCurrentHost, kCFPreferencesAnyHost] {
            CFPreferencesSynchronize(Self.domain, kCFPreferencesAnyUser, host)
            if let value = CFPreferencesCopyValue(Self.key, Self.domain, kCFPreferencesAnyUser, host) as? Bool {
                return value
            }
        }
        return nil
    }

    func set(_ value: Bool?) -> Bool {
        let stored = value.map { $0 as CFBoolean as CFPropertyList }
        var synced = true
        for host in [kCFPreferencesCurrentHost, kCFPreferencesAnyHost] {
            CFPreferencesSetValue(Self.key, stored, Self.domain, kCFPreferencesAnyUser, host)
            synced = CFPreferencesSynchronize(Self.domain, kCFPreferencesAnyUser, host) && synced
        }
        return synced && self.value == value
    }
}
