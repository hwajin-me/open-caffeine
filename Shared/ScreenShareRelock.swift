import Foundation
import os.log

/// The system-wide Screen Sharing preference that decides whether the Mac is locked again
/// when a remote viewer disconnects. macOS's `ScreensharingAgent` reads it for any user
/// (`RestoreMachineState` in `com.apple.RemoteManagement`, `kCFPreferencesAnyUser`): with
/// it on (the default) a Mac that was locked when the viewer connected is locked again
/// (`SACLockScreenImmediate`) the moment the viewer leaves. Only root can write it.
protocol RelockPreference {
    /// `nil` while unset, which Screen Sharing treats as on.
    var value: Bool? { get }
    /// `nil` removes it. Returns whether it stuck.
    func set(_ value: Bool?) -> Bool
}

/// "Don't lock with the lid closed", for Screen Sharing: while any user wants it, the helper
/// turns `RestoreMachineState` off, so leaving a screen-sharing session doesn't lock the Mac
/// that was just unlocked remotely. Put back as it was once nobody wants it any more, but
/// only if it was this that changed it.
final class ScreenShareRelock {
    private let store: LoggedOutUsers
    /// Exists while `RestoreMachineState` is off because of this, not someone else.
    private let ownedMarker: URL
    private let preference: RelockPreference
    private let log = Logger(subsystem: "com.opencaffeine.helper", category: "screen-share")
    private var users: Set<UInt32>

    init(store: LoggedOutUsers, ownedMarker: URL, preference: RelockPreference, userExists: (UInt32) -> Bool) {
        self.store = store
        self.ownedMarker = ownedMarker
        self.preference = preference
        users = store.all.filter(userExists)
    }

    var isOn: Bool { !users.isEmpty }

    /// - Returns: whether it was saved and applied.
    func set(_ on: Bool, for user: UInt32) -> Bool {
        var changed = users
        if on { changed.insert(user) } else { changed.remove(user) }
        if changed != users {
            do {
                try store.save(changed)
            } catch {
                log.error("Could not save the screen-sharing setting: \(String(describing: error), privacy: .public)")
                return false
            }
            users = changed
        }
        return apply()
    }

    /// The app was deleted, or is about to be.
    func forgetEveryone() -> Bool {
        users = []
        let saved: Bool
        do {
            try store.save([])
            saved = true
        } catch {
            log.error("Could not delete the screen-sharing setting: \(String(describing: error), privacy: .public)")
            saved = false
        }
        return apply() && saved
    }

    /// Makes the preference match: also after a restart, or after someone else changed it.
    @discardableResult
    func apply() -> Bool {
        let files = FileManager.default
        let owned = files.fileExists(atPath: ownedMarker.path)
        if isOn {
            guard preference.value != false else { return true }  // off already
            do {
                let folder = ownedMarker.deletingLastPathComponent()
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data().write(to: ownedMarker, options: .atomic)
            } catch {
                log.error("Could not mark the screen-sharing setting: \(String(describing: error), privacy: .public)")
                return false
            }
            guard preference.set(false) else {
                log.error("Could not turn off locking after screen sharing")
                return false
            }
            log.notice("Screen Sharing no longer locks the Mac when the viewer leaves")
            return true
        }
        guard owned else { return true }
        if preference.value == false {
            guard preference.set(nil) else {
                log.error("Could not put back locking after screen sharing")
                return false
            }
            log.notice("Screen Sharing locks the Mac again when the viewer leaves, as before")
        }
        try? files.removeItem(at: ownedMarker)
        rmdir(ownedMarker.deletingLastPathComponent().path)  // stays if it isn't empty
        return true
    }
}
