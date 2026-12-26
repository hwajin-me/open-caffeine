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
    func set(_ enabled: Bool, for user: UInt32) -> Bool {
        var changed = users
        if enabled { changed.insert(user) } else { changed.remove(user) }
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

    /// It turned the preference off and has to put it back. The helper keeps running
    /// meanwhile, so it can still do that if the app is deleted.
    var isOwned: Bool { FileManager.default.fileExists(atPath: ownedMarker.path) }

    /// Makes the preference match: also after a restart, or after someone else changed it.
    /// The marker holds the value from before (empty: unset), so it is put back exactly.
    @discardableResult
    func apply() -> Bool {
        let files = FileManager.default
        if isOn {
            let current = preference.value
            guard current != false else { return true }  // off already
            if !isOwned {
                do {
                    let folder = ownedMarker.deletingLastPathComponent()
                    try files.createDirectory(at: folder, withIntermediateDirectories: true)
                    try Data(current == true ? "true".utf8 : "".utf8).write(to: ownedMarker, options: .atomic)
                } catch {
                    let reason = String(describing: error)
                    log.error("Could not mark the screen-sharing setting: \(reason, privacy: .public)")
                    return false
                }
            }
            guard preference.set(false) else {
                log.error("Could not turn off locking after screen sharing")
                return false
            }
            log.notice("Screen Sharing no longer locks the Mac when the viewer leaves")
            return true
        }
        guard isOwned else { return true }
        // Someone else changed it since: theirs now, leave it.
        if preference.value == false {
            let original: Bool? = (try? Data(contentsOf: ownedMarker)) == Data("true".utf8) ? true : nil
            guard preference.set(original) else {
                log.error("Could not put back locking after screen sharing")
                return false
            }
            log.notice("Screen Sharing locks the Mac again when the viewer leaves, as before")
        }
        // A stale ownership marker could undo a later change by the user. Keep the
        // cleanup pending until the marker has actually gone.
        guard unlink(ownedMarker.path) == 0 || errno == ENOENT else { return false }
        rmdir(ownedMarker.deletingLastPathComponent().path)  // stays if it isn't empty
        return true
    }
}
