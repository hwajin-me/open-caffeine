import Foundation

/// Which duration chip the menu panel highlights.
enum DurationSelection: Equatable {
    case preset(CaffeineDuration)
    /// A running session of a length no chip offers.
    case custom

    /// A running session wins. When idle, it is `chosen`: what the next session will use.
    static func current(state: SessionState, chosen: CaffeineDuration) -> DurationSelection {
        guard case .active(let duration, _) = state else { return .preset(chosen) }
        return CaffeineDuration.standardPresets.contains(duration) ? .preset(duration) : .custom
    }
}
