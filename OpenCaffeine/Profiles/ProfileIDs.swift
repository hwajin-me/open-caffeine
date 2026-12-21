import Foundation

/// One element of a list that may not decode; it is then left out.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

enum ProfileIDs {
    /// The profile used when no other one is.
    static let defaultID = "default"

    static func isValid(_ id: String) -> Bool { SyncProfiles.isValidID(id) }

    static func newID() -> String { SyncProfiles.newID() }
}

/// How this Mac picks its profile: by the conditions, or always the same one.
enum ProfileSelection: Hashable {
    case automatic
    case fixed(String)

    init(raw: String) {
        self = raw.isEmpty ? .automatic : .fixed(raw)
    }

    var raw: String {
        switch self {
        case .automatic: return ""
        case .fixed(let id): return id
        }
    }
}
