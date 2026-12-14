import Foundation

/// One setting in the synced file: its value, when it changed and which Mac changed it.
///
///     { "value": "dark", "modified": "2026-12-14T09:30:00.000Z", "origin": "5f0c2a91" }
///
/// `"initial": true` marks a value a Mac had before it started syncing, rather than
/// a change someone made while syncing.
///
/// Which of two entries for the same setting wins, the same way on every Mac:
/// 1. A change beats an initial value, and both beat an entry that can't be read.
/// 2. Of two changes the later one wins. Of two initial values the earlier one
///    wins: the Mac that started syncing first sets the values, even if another Mac
///    joined before iCloud had shown it the file.
/// 3. At the same millisecond, the origin and then the value decide. Neither means
///    anything; every Mac just has to pick the same one.
struct SyncEntry: Equatable {
    private struct Details: Equatable {
        let value: JSONValue
        let modified: SyncTimestamp
        let origin: String
        let isInitial: Bool
    }

    /// As it is in the file, including fields a newer version may have added.
    let json: JSONValue
    /// `nil` for an entry that can't be read. It is kept, but never applied.
    private let details: Details?

    var value: JSONValue? { details?.value }
    var modified: SyncTimestamp? { details?.modified }

    init(json: JSONValue) {
        self.json = json
        guard let object = json.objectValue,
              let value = object["value"],
              let modified = object["modified"]?.stringValue.flatMap(SyncTimestamp.init(text:)) else {
            details = nil
            return
        }
        details = Details(
            value: value,
            modified: modified,
            origin: object["origin"]?.stringValue ?? "",
            isInitial: object["initial"]?.boolValue ?? false
        )
    }

    init(value: JSONValue, modified: SyncTimestamp, origin: String, isInitial: Bool = false) {
        var object: [String: JSONValue] = [
            "value": value, "modified": .string(modified.text), "origin": .string(origin)
        ]
        if isInitial { object["initial"] = .bool(true) }
        json = .object(object)
        details = Details(value: value, modified: modified, origin: origin, isInitial: isInitial)
    }

    /// A change made now, to the setting that `previous` describes. It always wins from
    /// `previous`: by its time or, if that can't get any later, by its origin.
    static func change(to value: JSONValue, from previous: SyncEntry?, origin: String, now: Date) -> SyncEntry {
        let modified = SyncTimestamp.next(after: previous?.modified, now: now)
        guard let last = previous?.details, modified == last.modified else {
            return SyncEntry(value: value, modified: modified, origin: origin)
        }
        return SyncEntry(value: value, modified: modified, origin: last.origin + "+")
    }

    func winner(against other: SyncEntry) -> SyncEntry {
        if json == other.json { return self }
        let mine = precedence, theirs = other.precedence
        if mine != theirs { return mine > theirs ? self : other }
        return json.canonicalText >= other.json.canonicalText ? self : other
    }

    // swiftlint:disable:next large_tuple
    private var precedence: (kind: Int, time: Int64, origin: String) {
        guard let details else { return (0, 0, "") }
        let time = details.modified.milliseconds
        return details.isInitial ? (1, -time, details.origin) : (2, time, details.origin)
    }
}
