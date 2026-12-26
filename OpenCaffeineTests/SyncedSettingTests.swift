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
        allRows()
    }

    private func allRows() -> [SyncedSetting] {
        SyncedSetting.all(
            settings: AppSettings(defaults: store.defaults), defaults: store.defaults, hotKey: hotKey
        )
    }

    func testProfileLibraryComesFirstAndIsOfferedOnceChanged() throws {
        let row = try XCTUnwrap(allRows().first)
        XCTAssertEqual(row.key, "profileLibrary")
        XCTAssertFalse(row.isCustomized())
        let settings = AppSettings(defaults: store.defaults)
        XCTAssertEqual(row.current, ProfileLibrary(defaultSettings: settings.profileSettings).json)
        XCTAssertNil(row.validated(.string("x")))
        XCTAssertNil(row.validated(.object([:])), "Not a library")
        settings.profileLibrary = "not json"
        XCTAssertEqual(row.current, ProfileLibrary(defaultSettings: settings.profileSettings).json)
    }

    func testUnchangedSyncSkipsRepeatValidation() {
        var validations = 0
        let row = SyncedSetting(
            key: "example", isCustomized: { true }, read: { .int(3) }, write: { _ in false },
            validated: { value in
                validations += 1
                return value
            }
        )
        var state = SyncState(origin: "here", settings: [row])
        state.adopt(SyncDocument(), settings: [row], now: Date())
        let document = state.document
        for _ in 0..<100 { state.adopt(document, settings: [row], now: Date()) }
        XCTAssertEqual(validations, 1)
        XCTAssertEqual(state.document, document)
    }

    func testLibraryCacheTracksChangesAndInvalidTextUsesLiveSettings() throws {
        let settings = AppSettings(defaults: store.defaults)
        let row = SyncedSetting.profileLibrary(settings: settings, defaults: store.defaults)
        var library = ProfileLibrary(defaultSettings: settings.profileSettings)
        settings.profileLibrary = library.text
        XCTAssertEqual(row.read(), library.json)
        XCTAssertEqual(row.read(), library.json)
        library.defaultSettings.dimDelaySeconds = 350
        settings.profileLibrary = library.text
        XCTAssertEqual(row.read(), library.json)
        settings.profileLibrary = "broken"
        settings.keepDisplayAwake.toggle()
        XCTAssertEqual(row.read(), ProfileLibrary(defaultSettings: settings.profileSettings).json)
    }

    func testWhatSyncs() {
        XCTAssertEqual(table().map(\.key).sorted(), [
            "appearanceMode", "hideCountdownSeconds", "hotKey", "iconStyle", "profileLibrary", "showCountdown",
            "sleepBelowBatteryPercent"
        ])
    }

    /// Catches a row whose name and setting don't belong together.
    func testEveryRowReadsBackWhatItWrites() throws {
        let values: [String: JSONValue] = [
            "appearanceMode": .string("dark"),
            "hideCountdownSeconds": .bool(true),
            "hotKey": .object(["keyCode": .int(8), "modifiers": .array([.string("option"), .string("command")])]),
            "iconStyle": .string("dot"),
            "profileLibrary": try XCTUnwrap(ProfileLibrary(
                defaultSettings: ProfileSettings(),
                profiles: [Profile(id: "p1", name: "Desk", settings: ProfileSettings())]
            ).json),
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
        let old = settings.filter { $0.key != "showCountdown" }
        var state = SyncState(origin: "a", settings: old)
        state.adopt(SyncDocument(), settings: old, now: Date())
        store.defaults.set(false, forKey: "showCountdown")
        state.startTracking(settings)
        state.recordLocalChanges(settings, now: Date())
        XCTAssertTrue(state.document.entries.isEmpty, "Having a value isn't a change")
        state.adopt(SyncDocument(), settings: settings, now: Date())
        XCTAssertEqual(state.document.entries["showCountdown"]?.value, .bool(false))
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
