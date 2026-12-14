import Foundation

/// XPC interface of `OpenCaffeineBrightnessGuard`, the per-user launchd agent that gives
/// darkened displays their brightness back when the app can't. The rules are
/// `BrightnessAgentCore`'s.
@objc protocol BrightnessAgentProtocol {
    /// Asks the agent to answer for these displays (JSON of `[DimmedDisplay]`). It writes
    /// them down first; only after a `true` may the app touch their brightness.
    func arm(owner: String, generation: Int, displays: Data, withReply reply: @escaping (Bool) -> Void)
    /// "Still here." `false`: the agent no longer answers for the displays, and may have
    /// given them their brightness back.
    func renew(owner: String, generation: Int, withReply reply: @escaping (Bool) -> Void)
    /// The app is done. The agent checks that every display is back, then forgets them.
    func release(owner: String)
}

enum BrightnessAgent {
    /// launchd label, Mach service name, and the agent's code-signing identifier.
    static let label = "com.opencaffeine.OpenCaffeine.brightness-guard"
    /// File name under `Contents/Library/LaunchAgents` for `SMAppService.agent(plistName:)`.
    static let plistName = "\(label).plist"
    static let appIdentifier = "com.opencaffeine.OpenCaffeine"
}
