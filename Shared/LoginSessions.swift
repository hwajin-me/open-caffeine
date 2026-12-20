import Foundation
import SystemConfiguration

/// The login sessions macOS lists. Thin shim (excluded from the coverage gate).
enum LoginSessions {
    private static let key = "State:/Users/ConsoleUser" as CFString

    /// Anyone with a session, also one switched away from. Nothing listed means nobody.
    /// macOS's own users don't count, e.g. `_mbsetupuser` while Setup Assistant runs.
    static var someoneIsLoggedIn: Bool {
        let info = SCDynamicStoreCopyValue(nil, key) as? [String: Any]
        let sessions = info?["SessionInfo"] as? [[String: Any]] ?? []
        return sessions.contains {
            let name = $0["kCGSSessionUserNameKey"] as? String ?? ""
            return $0["kCGSSessionUserIDKey"] as? Int ?? 0 != 0 && !name.hasPrefix("_")
        }
    }

    /// Calls `onChange` on the main queue when someone logs in, out or switches. Returns
    /// what to keep for as long as it should.
    static func observe(_ onChange: @escaping () -> Void) -> AnyObject? {
        final class Box {
            let onChange: () -> Void
            init(_ onChange: @escaping () -> Void) { self.onChange = onChange }
        }
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passRetained(Box(onChange)).toOpaque(),  // for the life of the process
            retain: nil, release: nil, copyDescription: nil
        )
        let store = SCDynamicStoreCreate(nil, "OpenCaffeineHelper" as CFString, { _, _, info in
            guard let info else { return }
            Unmanaged<Box>.fromOpaque(info).takeUnretainedValue().onChange()
        }, &context)
        guard let store else { return nil }
        SCDynamicStoreSetNotificationKeys(store, [key] as CFArray, nil)
        SCDynamicStoreSetDispatchQueue(store, .main)
        return store
    }
}
