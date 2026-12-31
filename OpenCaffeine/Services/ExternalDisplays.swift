/// A display macOS has online, as far as it matters for a shut lid.
struct OnlineDisplay: Equatable {
    var isBuiltIn: Bool
    var isAirPlay = false
    var isAsleep = false
}

/// Whether someone can be looking at a screen other than the built-in one.
///
/// - A monitor counts when the hardware says one is attached *and* macOS has a
///   display online that isn't built in. Both, because a virtual display is online
///   without hardware, and the hardware entry might outlast an unplugged cable.
/// - An AirPlay screen counts: it is a real screen somewhere, and macOS marks it.
/// - Any other virtual display doesn't. A Sidecar iPad can't be told apart from a
///   display that exists only in software (BetterDisplay), and the built-in panel
///   glowing under a shut lid is worse than an iPad that has to be woken.
/// - Where the hardware can't be read (Intel), everything not built in counts.
enum ExternalDisplays {
    /// An attached monitor elsewhere cannot make a virtual screen a safe replacement.
    static func canReplacePanel(asleep: Bool, virtual: Bool?, airPlay: Bool?, location: String?) -> Bool {
        !asleep && virtual == false && airPlay != true && location?.hasPrefix("IOService:/") == true
    }

    /// - Parameter monitorAttached: `nil` when the hardware can't be read.
    static func inUse(online: [OnlineDisplay], monitorAttached: Bool?) -> Bool {
        let others = online.filter { !$0.isBuiltIn }
        guard !others.isEmpty else { return false }
        return monitorAttached ?? true || others.contains(where: \.isAirPlay)
    }
}
