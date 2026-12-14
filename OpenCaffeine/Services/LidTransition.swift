/// Tells the lid moving from other news about a lid that stays as it is: the
/// clamshell message also arrives when only its "causes sleep" bit changes.
struct LidTransition {
    private(set) var closed: Bool

    /// Records the lid's latest state; `true` only when it really moved.
    mutating func moved(toClosed nowClosed: Bool) -> Bool {
        defer { closed = nowClosed }
        return nowClosed != closed
    }
}
