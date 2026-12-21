import Foundation

/// XPC interface of `OpenCaffeineHelper`, the root daemon behind "Stay awake with
/// lid closed". Kept tiny on purpose: everything here runs as root.
@objc protocol LidSleepHelperProtocol {
    /// Blocks (`true`) or restores (`false`) all system sleep, lid close included,
    /// via `pmset -a disablesleep`. Replies whether macOS accepted it.
    func setSleepDisabled(_ disabled: Bool, withReply reply: @escaping (Bool) -> Void)
    /// An update is about to end this app and open the new one: when this connection
    /// closes, sleep still comes back at once, but a shut lid gets a little longer.
    func expectRelaunch()
    /// Whether the helper keeps the Mac awake by itself while nobody is logged in.
    /// Remembered for the calling user, across restarts. Replies whether it was saved.
    func setStaysAwakeLoggedOut(_ on: Bool, withReply reply: @escaping (Bool) -> Void)
    /// Open Caffeine is being removed: forgets that, and the one below, for every user.
    func forgetLoggedOutUsers(withReply reply: @escaping (Bool) -> Void)
    /// Whether leaving a Screen Sharing session may lock the Mac again (`ScreenShareRelock`).
    /// Remembered for the calling user, across restarts. Replies whether it was applied.
    func setNoRelockAfterScreenSharing(_ on: Bool, withReply reply: @escaping (Bool) -> Void)
}

/// Names and trust rules shared by the app and the helper.
enum LidSleepHelper {
    /// Exists while sleep is, or may be, disabled. Written by the helper as root in a
    /// folder of its own; the app may look.
    static let marker = URL(fileURLWithPath: "/Library/Application Support/Open Caffeine/helper-disabled-sleep")
    /// The users who want the Mac awake while nobody is logged in. Written by the helper.
    static let loggedOutUsers = URL(fileURLWithPath: "/Library/Application Support/Open Caffeine/awake-logged-out")
    /// The users who don't want Screen Sharing to lock the Mac when they leave it.
    static let noRelockUsers = URL(
        fileURLWithPath: "/Library/Application Support/Open Caffeine/no-relock-after-sharing"
    )
    /// Exists while the helper, not someone else, turned Screen Sharing's relock off.
    static let noRelockOwned = URL(fileURLWithPath: "/Library/Application Support/Open Caffeine/relock-turned-off")
    /// launchd label, Mach service name, and the helper's code-signing identifier.
    static let label = "com.opencaffeine.OpenCaffeine.helper"
    /// File name under `Contents/Library/LaunchDaemons` for `SMAppService.daemon(plistName:)`.
    static let plistName = "\(label).plist"
    static let appIdentifier = "com.opencaffeine.OpenCaffeine"

    /// Code-signing requirement for the other side of the connection: the given
    /// identifier, signed by an Apple-issued certificate of this process's team.

    static func requirement(forPeer identifier: String) -> String? {
        PeerTrust.requirement(forPeer: identifier)
    }
}
