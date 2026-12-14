import Foundation

/// The synced file. Settings and fields this version doesn't know are kept as they are.
///
///     { "schema": 1, "settings": { "appearanceMode": { … }, … } }
///
/// Adding a setting or a field doesn't change `schema`. Raise it only for a change
/// that older versions would misread: they then leave the file alone.
struct SyncDocument: Equatable {
    static let schema = 1
    /// Far more than the settings need. A larger file isn't ours, and isn't read.
    static let maxBytes = 256 * 1024

    enum FormatError: Error {
        case damaged
        /// Written by a later version, in a format this one can't read.
        case newerSchema
        /// Wouldn't be read back, so it must not be written.
        case tooLarge
    }

    var entries: [String: SyncEntry] = [:]
    private var otherFields: [String: JSONValue] = [:]

    init() {}

    init(data: Data) throws {
        guard data.count <= Self.maxBytes,
              let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { throw FormatError.damaged }
        try self.init(json: json)
    }

    private init(json: JSONValue) throws {
        guard var fields = json.objectValue,
              let schema = fields.removeValue(forKey: "schema")?.intValue, schema > 0 else {
            throw FormatError.damaged
        }
        guard schema <= Self.schema else { throw FormatError.newerSchema }
        guard let settings = fields.removeValue(forKey: "settings")?.objectValue else { throw FormatError.damaged }
        entries = settings.mapValues(SyncEntry.init(json:))
        otherFields = fields
    }

    private var json: JSONValue {
        var fields = otherFields
        fields["schema"] = .int(Self.schema)
        fields["settings"] = .object(entries.mapValues(\.json))
        return .object(fields)
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(json) + Data("\n".utf8)
        guard data.count <= Self.maxBytes else { throw FormatError.tooLarge }
        return data
    }

    /// Both documents' settings; `SyncEntry` decides between entries for the same one.
    /// The order doesn't matter, except that this document's other fields are kept.
    func merged(with other: SyncDocument) -> SyncDocument {
        var merged = self
        merged.entries.merge(other.entries) { $0.winner(against: $1) }
        merged.otherFields.merge(other.otherFields) { mine, _ in mine }
        return merged
    }
}

extension SyncDocument: Codable {
    init(from decoder: Decoder) throws {
        try self.init(json: JSONValue(from: decoder))
    }

    func encode(to encoder: Encoder) throws {
        try json.encode(to: encoder)
    }
}
