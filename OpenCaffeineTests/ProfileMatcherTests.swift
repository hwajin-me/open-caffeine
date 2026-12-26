@testable import OpenCaffeine
import XCTest

final class ProfileMatcherTests: XCTestCase {
    private let office = LocationArea(name: "Office", latitude: 37.5665, longitude: 126.9780, radiusMeters: 500)

    /// 2027-01-13, a Wednesday, at the given time in the current time zone.
    private func wednesday(_ hour: Int, _ minute: Int = 0) -> Date {
        let parts = DateComponents(year: 2027, month: 1, day: 13, hour: hour, minute: minute)
        return Calendar.current.date(from: parts) ?? Date()
    }

    private func context(_ change: (inout ConditionContext) -> Void = { _ in }) -> ConditionContext {
        var context = ConditionContext(device: "mac1", date: wednesday(10))
        change(&context)
        return context
    }

    private func holds(_ rule: ProfileRule, negated: Bool = false, _ context: ConditionContext) -> Bool {
        ProfileMatcher.holds(ProfileCondition(negated: negated, rule: rule), for: "p1", context: context)
    }

    func testWiFi() {
        XCTAssertTrue(holds(.wifi(networks: ["Office", "Home"]), context { $0.network = "Home" }))
        XCTAssertFalse(holds(.wifi(networks: ["Office"]), context { $0.network = "office" }), "Exact names")
        XCTAssertFalse(holds(.wifi(networks: ["Office"]), context()), "Not on Wi-Fi")
        XCTAssertTrue(holds(.wifi(networks: ["Office"]), negated: true, context()))
    }

    func testLocation() {
        let near = ConditionContext.Coordinate(latitude: 37.5680, longitude: 126.9780)  // about 170 m
        let far = ConditionContext.Coordinate(latitude: 37.6000, longitude: 126.9780)
        XCTAssertTrue(holds(.location(office), context { $0.coordinate = near }))
        XCTAssertFalse(holds(.location(office), context { $0.coordinate = far }))
        XCTAssertFalse(holds(.location(office), context()), "Not known yet")
        var bad = office
        bad.latitude = 100
        XCTAssertFalse(holds(.location(bad), context { $0.coordinate = near }))
        XCTAssertEqual(ProfileMatcher.distance(from: near, to: office), 167, accuracy: 2)
    }

    func testDevice() {
        XCTAssertTrue(holds(.device(ids: ["mac1"]), context()))
        XCTAssertFalse(holds(.device(ids: ["mac2"]), context()))
        XCTAssertTrue(holds(.device(ids: ["mac2"]), negated: true, context()))
    }

    func testPower() {
        let battery = PowerStatus(onBattery: true, batteryPercent: 30)
        let adapter = PowerStatus(onBattery: false, batteryPercent: 90)
        XCTAssertTrue(holds(.power(.onBattery), context { $0.power = battery }))
        XCTAssertFalse(holds(.power(.onBattery), context { $0.power = adapter }))
        XCTAssertTrue(holds(.power(.onPowerAdapter), context { $0.power = adapter }))
        XCTAssertTrue(holds(.power(.below(percent: 31)), context { $0.power = battery }))
        XCTAssertFalse(holds(.power(.below(percent: 30)), context { $0.power = battery }))
        XCTAssertTrue(holds(.power(.atLeast(percent: 90)), context { $0.power = adapter }))
        XCTAssertFalse(holds(.power(.onBattery), context()), "No battery")
    }

    func testProcess() {
        let running = context { $0.processes = ["claude", "zsh"] }
        XCTAssertTrue(holds(.process(names: ["codex", "claude"]), running))
        XCTAssertFalse(holds(.process(names: ["Claude"]), running))
        XCTAssertTrue(holds(.process(names: ["codex"]), negated: true, running))
    }

    func testSchedule() {
        let workdays = ScheduleWindow.workdays
        XCTAssertTrue(ProfileMatcher.contains(workdays, date: wednesday(9)))
        XCTAssertFalse(ProfileMatcher.contains(workdays, date: wednesday(18)))
        XCTAssertFalse(ProfileMatcher.contains(workdays, date: wednesday(8, 59)))
        let weekend = ScheduleWindow(weekdays: [1, 7], startMinute: 0, endMinute: 0)
        XCTAssertFalse(ProfileMatcher.contains(weekend, date: wednesday(12)))
        XCTAssertTrue(ProfileMatcher.contains(ScheduleWindow(weekdays: [4], startMinute: 0, endMinute: 0),
                                              date: wednesday(23, 59)), "The whole day")
        // Tuesday 22:00 to 06:00: Wednesday morning, not Wednesday night.
        let night = ScheduleWindow(weekdays: [3], startMinute: 22 * 60, endMinute: 6 * 60)
        XCTAssertTrue(ProfileMatcher.contains(night, date: wednesday(5)))
        XCTAssertFalse(ProfileMatcher.contains(night, date: wednesday(23)))
        XCTAssertFalse(ProfileMatcher.contains(night, date: wednesday(7)))
        XCTAssertTrue(ProfileMatcher.contains(ScheduleWindow(weekdays: [4], startMinute: 22 * 60, endMinute: 6 * 60),
                                              date: wednesday(23)), "Wednesday night")
        // Saturday night reaches into Sunday.
        let saturday = ScheduleWindow(weekdays: [7], startMinute: 22 * 60, endMinute: 6 * 60)
        let sunday = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 17, hour: 3)) ?? Date()
        XCTAssertTrue(ProfileMatcher.contains(saturday, date: sunday))
        XCTAssertTrue(holds(.schedule(workdays), context()))
    }

    func testExternalDisplay() {
        XCTAssertTrue(holds(.externalDisplay, context { $0.externalDisplay = true }))
        XCTAssertFalse(holds(.externalDisplay, context { $0.externalDisplay = false }))
        XCTAssertTrue(holds(.externalDisplay, negated: true, context { $0.externalDisplay = false }))
        XCTAssertFalse(holds(.externalDisplay, context()), "Not read")
    }

    func testFocusAndUnknown() {
        XCTAssertTrue(holds(.focus, context { $0.focusProfile = "p1" }))
        XCTAssertFalse(holds(.focus, context { $0.focusProfile = "p2" }))
        XCTAssertFalse(holds(.focus, context()))
        XCTAssertFalse(holds(.unknown(.null), context()))
        XCTAssertFalse(holds(.unknown(.null), negated: true, context()), "Never holds, even negated")
    }

    func testAllOrAnyAndOrder() {
        var desk = Profile(id: "desk", name: "Desk", settings: ProfileSettings())
        desk.conditions = [
            ProfileCondition(rule: .device(ids: ["mac1"])), ProfileCondition(rule: .wifi(networks: ["Office"]))
        ]
        var agents = Profile(id: "agents", name: "Agents", settings: ProfileSettings())
        agents.conditions = [ProfileCondition(rule: .process(names: ["claude"]))]
        let library = ProfileLibrary(defaultSettings: ProfileSettings(), profiles: [desk, agents])
        let home = context { $0.network = "Home"; $0.processes = ["claude"] }
        XCTAssertFalse(ProfileMatcher.matches(desk, context: home))
        XCTAssertEqual(ProfileMatcher.active(in: library, selection: .automatic, context: home), "agents")
        desk.match = .any
        XCTAssertTrue(ProfileMatcher.matches(desk, context: home))
        let both = ProfileLibrary(defaultSettings: ProfileSettings(), profiles: [desk, agents])
        XCTAssertEqual(ProfileMatcher.active(in: both, selection: .automatic, context: home), "desk", "First wins")
        desk.isEnabled = false
        XCTAssertFalse(ProfileMatcher.matches(desk, context: home))
        XCTAssertFalse(ProfileMatcher.matches(Profile(name: "Empty", settings: ProfileSettings()), context: home))
        XCTAssertEqual(ProfileMatcher.active(in: library, selection: .automatic, context: context()), "default")
        XCTAssertEqual(ProfileMatcher.active(in: library, selection: .fixed("desk"), context: context()), "desk")
        XCTAssertEqual(ProfileMatcher.active(in: library, selection: .fixed("default"), context: home), "default")
        XCTAssertEqual(ProfileMatcher.active(in: library, selection: .fixed("gone"), context: home), "agents")
    }

    func testSameContextIgnoresSeconds() {
        let base = context { $0.date = wednesday(10, 0) }
        XCTAssertTrue(base.isSame(as: context { $0.date = wednesday(10, 0).addingTimeInterval(40) }))
        XCTAssertFalse(base.isSame(as: context { $0.date = wednesday(10, 1) }))
        XCTAssertFalse(base.isSame(as: context { $0.date = wednesday(10, 0); $0.network = "x" }))
    }

    func testNeeds() {
        var profile = Profile(name: "All", settings: ProfileSettings())
        profile.conditions = [
            .wifi(networks: []), .location(office), .power(.onBattery), .process(names: []),
            .device(ids: []), .schedule(.workdays), .focus, .externalDisplay, .unknown(.null)
        ].map { ProfileCondition(rule: $0) }
        XCTAssertEqual(ConditionNeeds([profile]), [.network, .location, .power, .processes, .displays, .schedule])
        profile.isEnabled = false
        XCTAssertEqual(ConditionNeeds([profile]), [])
    }
}
