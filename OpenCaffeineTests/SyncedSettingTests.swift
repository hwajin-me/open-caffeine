import Carbon.HIToolbox
@testable import OpenCaffeine
import XCTest

final class SyncedSettingTests: XCTestCase {
    private let store = TestDefaults()
    private let hotKey = FakeHotKeyStore()

    override func tearDown() {
        store.remove()
    }

    private func table() -> [SyncedSetting] {
        allRows().filter { !$0.key.hasPrefix("devices/") }
    }

    private func allRows() -> [SyncedSetting] {
        SyncedSetting.all(
            settings: AppSettings(defaults: store.defaults), defaults: store.defaults, hotKey: hotKey, device: "d"
        )
    }

    func testThisMacsProfileComesFirstAndIsOfferedOncePicked() throws {
        let row = try XCTUnwrap(allRows().first)
        XCTAssertEqual(row.key, "devices/d/profile")
        XCTAssertFalse(row.isCustomized())
        XCTAssertEqual(row.current, .string(""))
        XCTAssertEqual(row.validated(.string("Bad/ID")), nil)
        XCTAssertEqual(row.validated(.int(1)), nil)
        XCTAssertTrue(row.write(.string("abc123")))
        XCTAssertEqual(AppSettings(defaults: store.defaults).syncProfile, "abc123")
        XCTAssertTrue(row.isCustomized())
    }

    func testWhichSettingsProfilesKeepApart() {
        XCTAssertEqual(table().filter { $0.profile != nil }.map(\.key).sorted(), [
            "defaultDurationSeconds", "dimDelayMinutes", "keepDisplayAwake", "sleepBelowBatteryPercent"
        ])
        let settings = AppSettings(defaults: store.defaults)
        settings.syncProfile = "p1"
        let row = table().first { $0.key == "keepDisplayAwake" }
        XCTAssertEqual(row?.fileKey, "profiles/p1/keepDisplayAwake")
        XCTAssertEqual(table().first { $0.key == "hotKey" }?.fileKey, "hotKey")
    }

    func testWhatSyncs() {
        XCTAssertEqual(table().map(\.key).sorted(), [
            "appearanceMode", "defaultDurationSeconds", "dimDelayMinutes", "hideCountdownSeconds", "hotKey",
            "iconStyle", "keepDisplayAwake", "showCountdown", "sleepBelowBatteryPercent"
        ])
    }

    /// Catches a row whose name and setting don't belong together.
    func testEveryRowReadsBackWhatItWrites() throws {
        let values: [String: JSONValue] = [
            "appearanceMode": .string("dark"),
            "defaultDurationSeconds": .int(3600),
            "dimDelayMinutes": .int(10),
            "hideCountdownSeconds": .bool(true),
            "hotKey": .object(["keyCode": .int(8), "modifiers": .array([.string("option"), .string("command")])]),
            "iconStyle": .string("dot"),
            "keepDisplayAwake": .bool(false),
            "showCountdown": .bool(false),
            "sleepBelowBatteryPercent": .int(25)
        ]
        for setting in table() {
            let value = try XCTUnwrap(values[setting.key], setting.key)
            XCTAssertFalse(setting.isCustomized(), setting.key)
            XCTAssertNotNil(setting.current, "The default of \(setting.key) must be valid")
            XCTAssertNotEqual(setting.read(), value)
            XCTAssertEqual(setting.validated(value), value, setting.key)
            XCTAssertTrue(setting.write(value))
            XCTAssertEqual(setting.read(), value, setting.key)
            XCTAssertTrue(setting.isCustomized(), setting.key)
            if setting.key != "hotKey" { XCTAssertNotNil(store.defaults.object(forKey: setting.key)) }
            for other in values where other.key != setting.key {
                guard case .object = value else { continue }
                XCTAssertNil(setting.validated(other.value))
            }
        }
    }

    func testEveryPresetDurationIsAccepted() throws {
        let duration = try XCTUnwrap(table().first { $0.key == "defaultDurationSeconds" })
        for preset in CaffeineDuration.standardPresets {
            AppSettings(defaults: store.defaults).defaultDuration = preset
            XCTAssertNotNil(duration.current)
        }
        XCTAssertNil(duration.validated(.int(61)))
    }

    func testLocalValueThatMakesNoSenseIsNotShared() throws {
        store.defaults.set(5000, forKey: "sleepBelowBatteryPercent")
        var state = SyncState(origin: "a", settings: table())
        store.defaults.set(6000, forKey: "sleepBelowBatteryPercent")
        state.adopt(SyncDocument(), settings: table(), now: Date())
        XCTAssertTrue(state.document.entries.isEmpty)
    }

    /// An app update started syncing a setting that this Mac's state doesn't know.
    func testSettingAddedByAnUpdate() throws {
        let settings = table()
        let old = settings.filter { $0.key != "keepDisplayAwake" }
        var state = SyncState(origin: "a", settings: old)
        state.adopt(SyncDocument(), settings: old, now: Date())
        store.defaults.set(false, forKey: "keepDisplayAwake")
        state.startTracking(settings)
        state.recordLocalChanges(settings, now: Date())
        XCTAssertTrue(state.document.entries.isEmpty, "Having a value isn't a change")
        state.adopt(SyncDocument(), settings: settings, now: Date())
        XCTAssertEqual(state.document.entries["keepDisplayAwake"]?.value, .bool(false))
    }

    // MARK: Hot key

    func testHotKeyRoundTrip() throws {
        for modifiers in [controlKey, optionKey | shiftKey, cmdKey, cmdKey | optionKey | controlKey | shiftKey] {
            let hotKey = try XCTUnwrap(SyncedHotKey(keyCode: kVK_ANSI_E, carbonModifiers: modifiers))
            XCTAssertEqual(hotKey.carbonModifiers, modifiers)
            XCTAssertEqual(SyncedHotKey(json: hotKey.json), hotKey)
        }
    }

    func testHotKeyFollowsTheRecordersRules() {
        XCTAssertNil(SyncedHotKey(keyCode: kVK_ANSI_E, carbonModifiers: 0))
        XCTAssertNil(SyncedHotKey(keyCode: kVK_ANSI_E, carbonModifiers: shiftKey))
        XCTAssertNil(SyncedHotKey(keyCode: -1, carbonModifiers: cmdKey))
        XCTAssertNil(SyncedHotKey(keyCode: 128, carbonModifiers: cmdKey))
        XCTAssertEqual(SyncedHotKey(keyCode: kVK_F5, carbonModifiers: 0x20000)?.carbonModifiers, 0)
        XCTAssertNil(SyncedHotKey(json: .null))
        XCTAssertNil(SyncedHotKey(json: .object(["keyCode": .int(8)])))
        XCTAssertNil(SyncedHotKey(json: .object(["keyCode": .int(8), "modifiers": .array([.string("hyper")])])))
    }

    func testHotKeyTakenBySystem() throws {
        let hotKey = try XCTUnwrap(SyncedHotKey(keyCode: kVK_Space, carbonModifiers: cmdKey))
        func entry(_ enabled: Bool, _ keyCode: Int) -> [String: Any] {
            [
                kHISymbolicHotKeyEnabled: enabled, kHISymbolicHotKeyCode: keyCode,
                kHISymbolicHotKeyModifiers: cmdKey
            ]
        }
        XCTAssertTrue(hotKey.isTaken(by: [[:], entry(true, kVK_Space)]))
        XCTAssertFalse(hotKey.isTaken(by: [entry(false, kVK_Space), entry(true, kVK_Tab)]))
    }

    /// Written by hand in another order: the same hot key, so nothing to change.
    func testHotKeyModifierOrderDoesNotMatter() throws {
        hotKey.value = SyncedHotKey(keyCode: 8, carbonModifiers: cmdKey | optionKey)
        let setting = SyncedSetting.hotKey("hotKey", in: hotKey)
        let modifiers = JSONValue.array([.string("command"), .string("option")])
        let byHand = JSONValue.object(["keyCode": .int(8), "modifiers": modifiers])
        XCTAssertEqual(setting.validated(byHand), setting.read())
    }
}
