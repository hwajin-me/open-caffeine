@testable import OpenCaffeine
import XCTest

final class ProfileModelTests: XCTestCase {
    private func decode(_ text: String) -> ProfileLibrary? { ProfileLibrary(text: text) }

    func testEveryRuleSurvivesTheFile() throws {
        var profile = Profile(id: "p1", name: "Every", settings: ProfileSettings())
        profile.match = .any
        profile.isEnabled = false
        profile.conditions = [
            .wifi(networks: ["Office"]),
            .location(LocationArea(name: "Home", latitude: 1.5, longitude: -2.25, radiusMeters: 100)),
            .device(ids: ["abc"]),
            .power(.onBattery), .power(.onPowerAdapter), .power(.below(percent: 15)), .power(.atLeast(percent: 85)),
            .process(names: ["claude", "codex"]),
            .schedule(ScheduleWindow(weekdays: [1, 7], startMinute: 60, endMinute: 120)),
            .focus,
            .externalDisplay,
            .unknown(.object(["type": .string("bluetooth"), "device": .string("AirPods")]))
        ].map { ProfileCondition(negated: true, rule: $0) }
        let library = ProfileLibrary(defaultSettings: ProfileSettings(), profiles: [profile])
        let back = try XCTUnwrap(decode(library.text))
        XCTAssertEqual(back, library)
        XCTAssertEqual(back.json, library.json)
        XCTAssertEqual(back.profiles.first?.conditions.last?.rule.kind, nil)
    }

    func testDamagedPartsAreLeftOut() throws {
        let text = """
        {"defaultSettings":{"dimDelaySeconds":1,"defaultDurationSeconds":30},
         "profiles":[
          {"id":"ok1","name":"  Desk  ","conditions":[{"rule":{"type":"power","power":"sometimes"}},
                                                     {"negated":true,"rule":{"type":"wifi"}},
                                                     {"rule":{"type":"power","power":"below","percent":400}}]},
          {"id":"ok1","name":"Again"},
          {"id":"BAD","name":"Bad"},
          {"id":"default","name":"Default"},
          {"id":"ok2","name":"   "},
          {"name":"No ID"},
          {"id":"ok3","name":"Travel","match":"sometimes","settings":{"keepDisplayAwake":false}}
         ]}
        """
        let library = try XCTUnwrap(decode(text))
        XCTAssertEqual(library.defaultSettings.dimDelaySeconds, 5)
        XCTAssertEqual(library.defaultSettings.defaultDurationSeconds, 60)
        XCTAssertEqual(library.profiles.map(\.name), ["Desk", "Travel"])
        let rules = library.profiles[0].conditions.map(\.rule)
        XCTAssertEqual(rules[0], .unknown(.object(["type": .string("power"), "power": .string("sometimes")])))
        XCTAssertEqual(rules[1], .unknown(.object(["type": .string("wifi")])))
        XCTAssertEqual(rules[2], .power(.below(percent: 100)))
        XCTAssertEqual(library.profiles[1].match, .all)
        XCTAssertFalse(library.profiles[1].settings.keepDisplayAwake)
        XCTAssertFalse(library.profiles[1].settings.dimDisplaysWhenIdle)
        XCTAssertFalse(library.profiles[1].settings.keepUnlockedWithLidClosed, "Missing in 1.8.0: locks")
        XCTAssertEqual(decode(#"{"defaultSettings":{"keepUnlockedWithLidClosed":true}}"#)?
            .defaultSettings.keepUnlockedWithLidClosed, true)
    }

    private func firstRule(_ conditions: String) -> ProfileRule? {
        decode(#"{"defaultSettings":{},"profiles":[{"id":"a1","name":"A","conditions":"# + conditions + "}]}")?
            .profiles.first?.conditions.first?.rule
    }

    func testWhatIsNotALibraryOrARule() {
        XCTAssertEqual(firstRule(#"[{"rule":{}}]"#), .unknown(.object([:])))
        XCTAssertEqual(firstRule(#"[{"rule":5}]"#), .unknown(.int(5)))
        XCTAssertEqual(firstRule("[{}]"), .unknown(.null))
        var broken = ProfileLibrary(defaultSettings: ProfileSettings())
        broken.profiles = [Profile(id: "p1", name: "Nowhere", settings: ProfileSettings())]
        broken.profiles[0].conditions = [
            ProfileCondition(rule: .location(LocationArea(name: "", latitude: .nan, longitude: 0, radiusMeters: 100)))
        ]
        XCTAssertNil(broken.json)
        XCTAssertEqual(broken.jsonOrNull, .null)
        XCTAssertEqual(broken.text, "")
        XCTAssertNil(decode(""))
        XCTAssertNil(decode("[]"))
        XCTAssertNil(decode("{"))
        XCTAssertNil(decode("{}"), "Not a library")
        XCTAssertEqual(decode(#"{"defaultSettings":{}}"#)?.defaultSettings, ProfileSettings())
        XCTAssertEqual(decode(#"{"defaultSettings":{"defaultDurationSeconds":-5}}"#)?.defaultSettings
            .defaultDurationSeconds, -1)
    }

    func testPowerRuleNames() {
        XCTAssertNil(PowerRule(name: "x", percent: nil))
        XCTAssertEqual(PowerRule(name: "below", percent: nil), .below(percent: 20))
        XCTAssertEqual(PowerRule(name: "atLeast", percent: -3), .atLeast(percent: 0))
        XCTAssertEqual(PowerRule(name: "atLeast", percent: nil), .atLeast(percent: 80))
        XCTAssertNil(PowerRule.onPowerAdapter.percent)
        XCTAssertEqual(PowerRule.atLeast(percent: 5).percent, 5)
    }

    func testLibraryLookups() {
        var library = ProfileLibrary(
            defaultSettings: ProfileSettings(), profiles: [Profile(id: "p1", name: "Desk", settings: ProfileSettings())]
        )
        XCTAssertEqual(library.name(of: "default"), "Default")
        XCTAssertEqual(library.name(of: "p1"), "Desk")
        XCTAssertNil(library.name(of: "p2"))
        XCTAssertNil(library.settings(of: "p2"))
        var changed = ProfileSettings()
        changed.keepDisplayAwake = false
        library.setSettings(changed, of: "p1")
        library.setSettings(changed, of: "p2")
        XCTAssertEqual(library.settings(of: "p1"), changed)
        XCTAssertNotEqual(library.defaultSettings, changed)
        library.setSettings(changed, of: "default")
        XCTAssertEqual(library.defaultSettings, changed)
    }

    func testSettingsClampTheDelay() {
        let settings = ProfileSettings(
            keepDisplayAwake: false, dimDisplaysWhenIdle: true, dimDelaySeconds: 99_999,
            defaultDurationSeconds: 60, stayAwakeWithLidClosed: true
        )
        XCTAssertEqual(settings.dimDelaySeconds, 3600)
        XCTAssertEqual(ProfileSettings.clampedDelay(0), 5)
    }

    func testOnlyWiFiRuleReadsCurrentNetwork() {
        var reads = 0
        func network() -> String {
            reads += 1
            return "Office"
        }
        for kind in ProfileRuleKind.allCases { _ = kind.newRule(device: "mac", network: network()) }
        XCTAssertEqual(reads, 1)
    }

    func testSelectionAndKinds() {
        XCTAssertEqual(ProfileSelection(raw: ""), .automatic)
        XCTAssertEqual(ProfileSelection(raw: "p1"), .fixed("p1"))
        XCTAssertEqual(ProfileSelection.fixed("p1").raw, "p1")
        XCTAssertEqual(ProfileSelection.automatic.raw, "")
        for kind in ProfileRuleKind.allCases {
            XCTAssertEqual(kind.newRule(device: "d", network: "Home").kind, kind)
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertFalse(kind.systemImage.isEmpty)
            XCTAssertEqual(kind.id, kind)
        }
        XCTAssertEqual(ProfileRuleKind.wifi.newRule(device: "d", network: nil), .wifi(networks: []))
        XCTAssertEqual(ProfileRuleKind.device.newRule(device: "d", network: nil), .device(ids: ["d"]))
        XCTAssertFalse(LocationArea(name: "", latitude: 0, longitude: 0, radiusMeters: 1).isValid)
        XCTAssertTrue(ProfileIDs.isValid(ProfileIDs.newID()))
    }

    func testRuleParts() {
        let area = LocationArea(name: "", latitude: 1, longitude: 2, radiusMeters: 100)
        XCTAssertEqual(ProfileRule.wifi(networks: ["a"]).networks, ["a"])
        XCTAssertEqual(ProfileRule.location(area).area, area)
        XCTAssertEqual(ProfileRule.device(ids: ["d"]).deviceIDs, ["d"])
        XCTAssertEqual(ProfileRule.power(.onBattery).powerRule, .onBattery)
        XCTAssertEqual(ProfileRule.process(names: ["p"]).processNames, ["p"])
        XCTAssertEqual(ProfileRule.schedule(.workdays).window, .workdays)
        let other = ProfileRule.focus
        XCTAssertNil(other.networks)
        XCTAssertNil(other.area)
        XCTAssertNil(other.deviceIDs)
        XCTAssertNil(other.powerRule)
        XCTAssertNil(other.processNames)
        XCTAssertNil(other.window)
    }

    func testDurationFromSeconds() {
        XCTAssertEqual(CaffeineDuration(seconds: -1), .forever)
        XCTAssertEqual(CaffeineDuration(seconds: 3600), .hours(1))
        XCTAssertEqual(CaffeineDuration(seconds: 61), .custom(seconds: 61))
    }
}
