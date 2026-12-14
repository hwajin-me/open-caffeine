/// Tells the lid closing from other news about a lid that is already shut: the
/// clamshell message also arrives when only its "causes sleep" bit changes.
struct LidTransition {
    private(set) var closed: Bool

    /// Records the lid's latest state; `true` only when it just went from open to shut.
    mutating func justClosed(_ nowClosed: Bool) -> Bool {
        defer { closed = nowClosed }
        return nowClosed && !closed
    }
}
