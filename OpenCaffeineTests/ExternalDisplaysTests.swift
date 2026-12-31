@testable import OpenCaffeine
import XCTest

final class ExternalDisplaysTests: XCTestCase {
    private let builtIn = OnlineDisplay(isBuiltIn: true)
    private let other = OnlineDisplay(isBuiltIn: false)
    private let airPlay = OnlineDisplay(isBuiltIn: false, isAirPlay: true)

    func testSleepingMonitorAndAwakeVirtualScreenCannotReplacePanel() {
        let hardware = "IOService:/monitor"
        let eligible = ExternalDisplays.canReplacePanel
        XCTAssertFalse(eligible(true, false, false, hardware))
        XCTAssertFalse(eligible(false, true, false, hardware))
        XCTAssertFalse(eligible(false, nil, false, hardware))
        XCTAssertFalse(eligible(false, false, true, hardware))
        XCTAssertFalse(eligible(false, false, false, nil))
        XCTAssertTrue(eligible(false, false, false, hardware))
    }

    func testWhatCountsAsAScreenSomeoneUses() {
        struct Case {
            let name: String, online: [OnlineDisplay], monitor: Bool?, expected: Bool
            init(_ name: String, _ online: [OnlineDisplay], _ monitor: Bool?, _ expected: Bool) {
                (self.name, self.online, self.monitor, self.expected) = (name, online, monitor, expected)
            }
        }
        let cases = [
            Case("monitor", [builtIn, other], true, true),
            Case("monitor, built-in off", [other], true, true),
            Case("BetterDisplay or Sidecar only", [builtIn, other], false, false),
            Case("AirPlay", [builtIn, airPlay], false, true),
            Case("unplugged, hardware entry left over", [builtIn], true, false),
            Case("nothing", [builtIn], false, false),
            Case("Intel, some display", [builtIn, other], nil, true),
            Case("Intel, nothing", [builtIn], nil, false)
        ]
        for test in cases {
            XCTAssertEqual(
                ExternalDisplays.inUse(online: test.online, monitorAttached: test.monitor), test.expected, test.name
            )
        }
    }
}
