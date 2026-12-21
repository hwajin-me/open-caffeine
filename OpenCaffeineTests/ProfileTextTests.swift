@testable import OpenCaffeine
import XCTest

final class ProfileTextTests: XCTestCase {
    private let symbols = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private func describe(_ rule: ProfileRule, negated: Bool = false) -> String {
        ProfileText.describe(ProfileCondition(negated: negated, rule: rule)) { $0 == "d1" ? "this Mac" : "Mac \($0)" }
    }

    func testDelay() {
        XCTAssertEqual(ProfileText.delay(1), "1 second")
        XCTAssertEqual(ProfileText.delay(45), "45 seconds")
        XCTAssertEqual(ProfileText.delay(60), "1 minute")
        XCTAssertEqual(ProfileText.delay(600), "10 minutes")
        XCTAssertEqual(ProfileText.delay(150), "2 min 30 s")
    }

    func testListsAndTimes() {
        XCTAssertEqual(ProfileText.list(" claude, codex,,claude , "), ["claude", "codex"])
        XCTAssertEqual(ProfileText.text(["a", "b"]), "a, b")
        XCTAssertEqual(ProfileText.time(9 * 60 + 5), "09:05")
        XCTAssertFalse(ProfileText.agentPresets.isEmpty)
        XCTAssertTrue(ProfileText.dimDelayPresets.allSatisfy(ProfileSettings.dimDelayRange.contains))
    }

    func testDays() {
        XCTAssertEqual(ProfileText.days(Set(1...7), symbols: symbols), "Every day")
        XCTAssertEqual(ProfileText.days([2, 3, 4, 5, 6], symbols: symbols), "Mon–Fri")
        XCTAssertEqual(ProfileText.days([1, 7], symbols: symbols), "Weekends")
        XCTAssertEqual(ProfileText.days([], symbols: symbols), "No days")
        XCTAssertEqual(ProfileText.days([1, 2, 4], symbols: symbols), "Mon, Wed, Sun")
        XCTAssertFalse(ProfileText.days([3]).isEmpty)
    }

    func testDescribe() {
        XCTAssertTrue(describe(.wifi(networks: ["Office"])).hasPrefix("Wi-Fi is Office"))
        XCTAssertTrue(describe(.wifi(networks: []), negated: true).contains("is not (none)"))
        XCTAssertEqual(describe(.location(LocationArea(name: "", latitude: 0, longitude: 0, radiusMeters: 100))),
                       "Near a place")
        XCTAssertEqual(describe(.location(LocationArea(name: "Home", latitude: 0, longitude: 0, radiusMeters: 100)),
                                negated: true), "Not near Home")
        XCTAssertEqual(describe(.device(ids: ["d1"])), "Mac is this Mac")
        XCTAssertEqual(describe(.power(.onBattery)), "On battery")
        XCTAssertEqual(describe(.power(.onBattery), negated: true), "On power adapter")
        XCTAssertEqual(describe(.power(.onPowerAdapter)), "On power adapter")
        XCTAssertEqual(describe(.power(.onPowerAdapter), negated: true), "On battery")
        XCTAssertEqual(describe(.power(.below(percent: 20))), "Battery below 20%")
        XCTAssertEqual(describe(.power(.below(percent: 20)), negated: true), "Battery at 20% or more")
        XCTAssertEqual(describe(.power(.atLeast(percent: 80))), "Battery at 80% or more")
        XCTAssertEqual(describe(.power(.atLeast(percent: 80)), negated: true), "Battery below 80%")
        XCTAssertEqual(describe(.process(names: ["claude"])), "claude running")
        XCTAssertEqual(describe(.process(names: ["claude"]), negated: true), "None of claude running")
        let window = ScheduleWindow(weekdays: [], startMinute: 60, endMinute: 120)
        XCTAssertEqual(describe(.schedule(window)), "No days 01:00–02:00")
        XCTAssertEqual(describe(.schedule(window), negated: true), "Outside No days 01:00–02:00")
        XCTAssertEqual(describe(.focus), "Its Focus is on")
        XCTAssertEqual(describe(.focus, negated: true), "Its Focus is off")
        XCTAssertEqual(describe(.externalDisplay), "External monitor in use")
        XCTAssertEqual(describe(.externalDisplay, negated: true), "No external monitor")
        XCTAssertEqual(describe(.unknown(.null)), "A condition from a newer version")
    }

    func testSummary() {
        var profile = Profile(name: "Desk", settings: ProfileSettings())
        XCTAssertEqual(ProfileText.summary(of: profile) { $0 }, "No conditions: used only when picked")
        profile.conditions = [ProfileCondition(rule: .focus), ProfileCondition(rule: .power(.onBattery))]
        XCTAssertEqual(ProfileText.summary(of: profile) { $0 }, "Its Focus is on and On battery")
        profile.match = .any
        XCTAssertEqual(ProfileText.summary(of: profile) { $0 }, "Its Focus is on or On battery")
        profile.isEnabled = false
        XCTAssertEqual(ProfileText.summary(of: profile) { $0 }, "Off")
    }
}
