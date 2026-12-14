@testable import OpenCaffeine
import XCTest

final class SyncDocumentTests: XCTestCase {
    private func entry(
        _ value: JSONValue, at milliseconds: Int64, by origin: String = "a", initial: Bool = false
    ) -> SyncEntry {
        SyncEntry(
            value: value, modified: SyncTimestamp(milliseconds: 1_800_000_000_000 + milliseconds),
            origin: origin, isInitial: initial
        )
    }

    private func assertWins(_ winner: SyncEntry, over loser: SyncEntry, line: UInt = #line) {
        XCTAssertEqual(winner.winner(against: loser), winner, line: line)
        XCTAssertEqual(loser.winner(against: winner), winner, line: line)
    }

    func testWhichEntryWins() {
        assertWins(entry(.int(1), at: 2), over: entry(.int(2), at: 1))
        assertWins(entry(.int(1), at: 1), over: entry(.int(2), at: 9, initial: true))
        assertWins(entry(.int(1), at: 1, initial: true), over: entry(.int(2), at: 9, initial: true))
        assertWins(entry(.int(1), at: 9, initial: true), over: SyncEntry(json: .string("?")))
        assertWins(entry(.int(1), at: 1, by: "b"), over: entry(.int(2), at: 1, by: "a"))
        assertWins(entry(.int(2), at: 1), over: entry(.int(1), at: 1))
        assertWins(SyncEntry(json: .int(2)), over: SyncEntry(json: .int(1)))
    }

    /// Whatever order Macs see each other's files in, they end with the same one.
    func testMergeOrderDoesNotMatter() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let documents = (0..<4).map { index in
                var document = SyncDocument()
                for key in ["x", "y"] where Bool.random(using: &generator) {
                    document.entries[key] = entry(
                        .int(.random(in: 0...2)), at: .random(in: 0...2),
                        by: "\(index % 2)", initial: Bool.random(using: &generator)
                    )
                }
                return document
            }
            let forwards = documents.reduce(SyncDocument()) { $0.merged(with: $1) }
            let backwards = documents.reversed().reduce(SyncDocument()) { $0.merged(with: $1) }
            XCTAssertEqual(forwards, backwards)
            XCTAssertEqual(forwards.merged(with: documents[0]), forwards)
        }
    }

    func testFileIsReadableAndRoundTrips() throws {
        var document = SyncDocument()
        document.entries["appearanceMode"] = entry(.string("dark"), at: 5)
        let data = try document.data()
        XCTAssertEqual(String(bytes: data, encoding: .utf8), """
        {
          "schema" : 1,
          "settings" : {
            "appearanceMode" : {
              "modified" : "2027-01-15T08:00:00.005Z",
              "origin" : "a",
              "value" : "dark"
            }
          }
        }

        """)
        XCTAssertEqual(try SyncDocument(data: data), document)
    }

    func testEntriesThatCannotBeReadHaveNoValue() {
        let time = JSONValue.string("2027-01-01T00:00:00Z")
        for json: JSONValue in [
            .null, .array([]), .object([:]), .object(["value": .int(1)]), .object(["modified": time]),
            .object(["value": .int(1), "modified": .int(5)]),
            .object(["value": .int(1), "modified": .string("yesterday")]),
            .object(["value": .int(1), "modified": .string("1970-01-01T00:00:00Z")]),
            .object(["value": .int(1), "modified": .string("9999-01-01T00:00:00Z")])
        ] {
            XCTAssertNil(SyncEntry(json: json).value)
            XCTAssertNil(SyncEntry(json: json).modified)
        }
        XCTAssertEqual(SyncEntry(json: .object(["value": .null, "modified": time])).value, .null)
    }

    func testTimestampTextRoundTripsExactly() {
        for _ in 0..<5000 {
            let timestamp = SyncTimestamp(milliseconds: .random(in: SyncTimestamp.validMilliseconds))
            XCTAssertEqual(SyncTimestamp(text: timestamp.text), timestamp)
        }
    }

    func testTimestampsStayInRange() {
        let valid = SyncTimestamp.validMilliseconds
        XCTAssertEqual(SyncTimestamp(Date(timeIntervalSince1970: .infinity)).milliseconds, valid.upperBound)
        XCTAssertEqual(SyncTimestamp(.distantPast).milliseconds, valid.lowerBound)
        let last = SyncTimestamp(milliseconds: .max)
        XCTAssertEqual(SyncTimestamp.next(after: last, now: Date()), last)
    }

    /// Even from an entry whose time can't get any later, and whose origin sorts last.
    func testAChangeAlwaysWinsFromWhatItChanges() {
        var entry = SyncEntry(
            value: .int(9), modified: SyncTimestamp(milliseconds: .max), origin: "zzz"
        )
        for value in (0..<5).reversed() {
            let change = SyncEntry.change(to: .int(value), from: entry, origin: "a", now: Date())
            assertWins(SyncEntry(json: change.json), over: entry)
            entry = change
        }
    }

    func testJSONValueAccessors() {
        XCTAssertNil(JSONValue.int(1).objectValue)
        XCTAssertNil(JSONValue.int(1).stringValue)
        XCTAssertNil(JSONValue.int(1).boolValue)
        XCTAssertNil(JSONValue.bool(true).intValue)
        XCTAssertEqual(JSONValue.double(.infinity).canonicalText, "")
    }
}
