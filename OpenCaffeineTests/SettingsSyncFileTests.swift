@testable import OpenCaffeine
import XCTest

/// Missing, damaged and newer files.
@MainActor
final class SettingsSyncFileTests: SimulatedMacTestCase {
    func testDeletedFileAndFolderAreMadeAgain() throws {
        let (first, _) = try makeSyncedPair()
        let before = first.fileText
        try FileManager.default.removeItem(at: first.file.file.url)
        first.file.fileChanged()
        XCTAssertEqual(first.fileText, before)
        try FileManager.default.removeItem(at: first.file.file.folder)
        first.file.fileChanged()
        XCTAssertEqual(first.fileText, before)
        XCTAssertEqual(first.settings.appearanceMode, .light)
    }

    func testDamagedFileIsReplacedWithoutChangingSettings() throws {
        let (first, _) = try makeSyncedPair()
        let before = first.fileText
        let nested = String(repeating: "[", count: 100_000)
        let huge = #"{"schema":1,"settings":{"x":""# + String(repeating: "a", count: 300_000) + #""}}"#
        for text in ["", "{", "[]", "null", #"{"schema":0}"#, #"{"schema":1,"settings":[]}"#, nested, huge] {
            try first.writeFile(text)
            first.file.fileChanged()
            XCTAssertEqual(first.settings.appearanceMode, .light)
            XCTAssertEqual(first.fileText, before, "For \(text.prefix(30))")
        }
    }

    func testValuesThatMakeNoSenseAreIgnoredButKept() throws {
        let (first, _) = try makeSyncedPair()
        let time = "2090-01-01T00:00:00.000Z"
        let text = """
        {"schema": 1, "settings": {
          "appearanceMode": {"value": "sepia", "modified": "\(time)"},
          "iconStyle": {"value": 7, "modified": "\(time)"},
          "sleepBelowBatteryPercent": {"value": 900, "modified": "\(time)"},
          "defaultDurationSeconds": {"value": -99, "modified": "\(time)"},
          "showCountdown": {"value": "no", "modified": "\(time)"},
          "hotKey": {"value": {"keyCode": 0, "modifiers": []}, "modified": "\(time)"}
        }}
        """
        try first.writeFile(text)
        first.file.fileChanged()
        XCTAssertEqual(first.settings.appearanceMode, .light)
        XCTAssertEqual(first.settings.iconStyle, .defaultStyle)
        XCTAssertEqual(first.settings.sleepBelowBatteryPercent, 0)
        XCTAssertEqual(first.settings.defaultDuration, .forever)
        XCTAssertTrue(first.settings.showCountdown)
        XCTAssertNil(first.hotKey.value)
        XCTAssertEqual(try first.document().entries["appearanceMode"]?.value, .string("sepia"))

        // A choice made here still replaces them.
        first.edit { $0.settings.appearanceMode = .dark }
        XCTAssertEqual(try first.document().entries["appearanceMode"]?.value, .string("dark"))
    }

    func testUnknownSettingsAndFieldsAreKept() throws {
        let (first, _) = try makeSyncedPair()
        try first.writeFile("""
        {"schema": 1, "note": "hi", "settings": {
          "fromTheFuture": {"value": [1, 2.5, null], "modified": "2027-01-01T00:00:00Z", "more": true},
          "oddShape": 12
        }}
        """)
        first.file.fileChanged()
        first.edit { $0.settings.showCountdown = false }
        let text = try XCTUnwrap(first.fileText)
        XCTAssertTrue(text.contains(#""note" : "hi""#))
        XCTAssertTrue(text.contains(#""more" : true"#))
        XCTAssertTrue(text.contains(#""oddShape" : 12"#))
        XCTAssertEqual(
            try first.document().entries["fromTheFuture"]?.value, .array([.int(1), .double(2.5), .null])
        )
        XCTAssertEqual(try first.document().entries["showCountdown"]?.value, .bool(false))
    }

    func testFileInANewerFormatIsLeftAloneUntilItCanBeRead() throws {
        let (first, _) = try makeSyncedPair()
        let before = try XCTUnwrap(first.fileText)
        let newer = #"{"schema": 2, "settings": "elsewhere"}"#
        try first.writeFile(newer)
        first.edit { $0.settings.appearanceMode = .dark }
        XCTAssertEqual(first.sync.status, .problem(.newerVersion))
        XCTAssertEqual(first.fileText, newer)
        XCTAssertEqual(first.settings.appearanceMode, .dark)
        try first.writeFile(before)
        first.file.fileChanged()
        XCTAssertEqual(try first.document().entries["appearanceMode"]?.value, .string("dark"))
    }

    /// Two files that are each small enough, but not together.
    func testFileThatWouldGetTooLargeToReadIsNotWritten() throws {
        let (first, _) = try makeSyncedPair()
        func text(_ key: String) -> String {
            let filler = String(repeating: "x", count: 150_000)
            return #"{"schema":1,"settings":{"\#(key)":{"value":"\#(filler)","modified":"2027-01-01T00:00:00Z"}}}"#
        }
        try first.writeFile(text("one"))
        first.file.fileChanged()
        let before = first.fileText
        XCTAssertEqual(first.sync.status, .synced(Date(timeIntervalSince1970: first.clock)))
        first.addConflict(text("two"))
        for _ in 0..<3 { first.file.fileChanged() }
        XCTAssertEqual(first.sync.status, .problem(.tooLarge))
        XCTAssertEqual(first.fileText, before)
        XCTAssertEqual(first.resolvedConflicts, 0, "The copy is the only record of its settings")
        XCTAssertTrue(first.schedule.pending.isEmpty)
        XCTAssertEqual(first.settings.appearanceMode, .light)
    }

    /// Nothing to put in its place: another Mac may still know the settings.
    func testDamagedFileStaysWhenThisMacHasNothingToWrite() throws {
        let mac = try makeMac("a")
        try mac.writeFile("{")
        mac.turnOn()
        XCTAssertEqual(mac.fileText, "{")
        mac.edit { $0.settings.appearanceMode = .dark }
        XCTAssertEqual(try mac.document().entries["appearanceMode"]?.value, .string("dark"))
    }
}
