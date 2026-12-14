@testable import OpenCaffeine
import XCTest

/// Everything that can go wrong while displays are dark, with the real rules of the app
/// and the agent. Two things must always hold: a dark display's level is in the journal,
/// and whoever is left gives it back.
final class BrightnessAgentFailureTests: XCTestCase {
    func testAnyTwoFailuresInEitherOrder() {
        for first in DarkMac.Failure.allCases {
            for gap in [0, 0.5, 1.5, 3, 5, 11] {
                for second in DarkMac.Failure.allCases {
                    let name = "\(first), \(gap) s, \(second)"
                    let mac = DarkMac()
                    XCTAssertTrue(mac.isDark, name)
                    mac.happen(first)
                    mac.pass(gap)
                    mac.happen(second)
                    mac.pass(15)
                    if !mac.isAppWell, mac.isAgentWell { XCTAssertTrue(mac.isLit, "\(name): nobody lit the displays") }
                    if !mac.isAgentWell, mac.isAppWell { XCTAssertTrue(mac.isLit, "\(name): dark without an agent") }
                    XCTAssertNil(mac.broken, name)
                    mac.recoverEverything()
                    XCTAssertTrue(mac.isLit, "\(name): still dark in the end")
                    XCTAssertNil(mac.journal.stored, name)
                }
            }
        }
    }

    /// The order the user would see it in: both are killed at once.
    func testAppAndAgentKilledTogether() {
        for agentFirst in [true, false] {
            let mac = DarkMac()
            mac.happen(agentFirst ? .killAgent : .killApp)
            mac.happen(agentFirst ? .killApp : .killAgent)
            mac.pass(1 + BrightnessAgentCore.startGrace)
            XCTAssertTrue(mac.isLit)
            mac.pass(5)
            XCTAssertNil(mac.journal.stored)
            XCTAssertNil(mac.guardian.core)
        }
    }

    func testAnAppThatHangsLosesTheDisplaysAndNoticesWhenItGoesOn() {
        let mac = DarkMac()
        mac.happen(.hangApp)
        mac.pass(BrightnessAgentCore.leaseTime - 2.5)
        XCTAssertTrue(mac.isDark, "a short hiccup does nothing")
        mac.pass(3)
        XCTAssertTrue(mac.isLit)
        mac.pass(60)
        XCTAssertTrue(mac.isLit)
        mac.resumeApp()
        mac.pass(3)
        XCTAssertTrue(mac.isDark, "still nobody at the Mac")
        mac.app?.restore()
        mac.pass(5)
        XCTAssertTrue(mac.isLit)
        XCTAssertNil(mac.journal.stored)
    }

    /// Both at once: the new agent finds nobody who answers, and the app finds out later.
    func testAnAgentKilledWhileTheAppHangs() {
        let mac = DarkMac()
        mac.happen(.hangApp)
        mac.happen(.killAgent)
        mac.pass(1 + BrightnessAgentCore.startGrace)
        XCTAssertTrue(mac.isLit)
        mac.pass(60)
        mac.resumeApp()
        mac.pass(3)
        XCTAssertTrue(mac.isDark)
        XCTAssertEqual(mac.journal.stored?.displays.map(\.level), [0.8, 0.4])
    }

    func testACrashBetweenTheJournalAndTheDimming() {
        let mac = DarkMac(dark: false)
        mac.journal.stored = BrightnessJournal(
            owner: "app", displays: [DimmedDisplay(id: "a", hardware: "hw-a", level: 0.8)]
        )
        mac.guardian.launch()
        mac.pass(5)
        XCTAssertEqual(mac.displays.setCount, 0)
        XCTAssertNil(mac.journal.stored)
        XCTAssertEqual(mac.guardian.exits, 1)
    }

    func testAnAgentKilledWhileItRestores() {
        let mac = DarkMac()
        mac.displays.screens["b"]?.isStuck = true
        mac.happen(.killApp)
        mac.pass(2)
        XCTAssertEqual(mac.displays.level("a"), 0.8)
        XCTAssertEqual(mac.journal.stored?.displays.map(\.id), ["b"])
        mac.happen(.killAgent)
        mac.displays.screens["b"]?.isStuck = false
        mac.pass(1 + BrightnessAgentCore.startGrace)
        XCTAssertTrue(mac.isLit)
    }

    /// After a power cut the agent starts at login; if the user turned it off, the app does it.
    func testRebootWhileDark() {
        for isAgentOn in [true, false] {
            let mac = DarkMac()
            mac.reboot(withAgent: isAgentOn)
            mac.pass(BrightnessAgentCore.startGrace)
            XCTAssertEqual(mac.isLit, isAgentOn)
            mac.openApp()
            mac.pass(5)
            XCTAssertTrue(mac.isLit)
            XCTAssertNil(mac.journal.stored)
        }
    }

    func testAMonitorThatIsAwayGetsItsLevelWhenItReturns() {
        let mac = DarkMac()
        mac.displays.screens["b"]?.isOnline = false
        mac.happen(.killApp)
        mac.pass(120)
        XCTAssertNil(mac.guardian.core, "doesn't wait for a monitor that may never return")
        XCTAssertEqual(mac.journal.stored?.displays.map(\.id), ["b"])
        mac.displays.screens["b"]?.isOnline = true
        mac.openApp()
        mac.pass(5)
        XCTAssertTrue(mac.isLit)
        XCTAssertNil(mac.journal.stored)
    }

    /// The second one only gets its black windows, and can't make the agent or the journal
    /// forget about the first one's displays.
    func testTwoCopiesOfTheApp() {
        let mac = DarkMac()
        let line = FakeGuardian(mac.displays, journal: mac.journal, time: mac.time)
        line.sameAgent(as: mac.guardian)
        let second = BrightnessDimmer(
            control: mac.displays, journal: mac.journal, guardian: line, owner: "second", schedule: mac.time.schedule
        )
        mac.displays.screens["c"] = FakeDisplays.Screen(level: 1)
        second.restoreLeftovers()
        second.darken()
        mac.pass(20)
        XCTAssertTrue(mac.isDark)
        XCTAssertEqual(mac.displays.level("c"), 1)
        XCTAssertEqual(mac.journal.stored?.owner, "app")
        line.appIsGone()
        mac.pass(20)
        XCTAssertTrue(mac.isDark)
        mac.happen(.killApp)
        XCTAssertTrue(mac.isLit)
    }

    func testAnAgentThatKeepsDyingIsGivenUpOn() {
        let mac = DarkMac()
        mac.pass(60)
        for _ in 0..<5 {
            XCTAssertTrue(mac.isDark)
            mac.happen(.killAgent)
        }
        XCTAssertTrue(mac.isDark)
        mac.happen(.killAgent)
        XCTAssertTrue(mac.isLit)
        mac.pass(60)
        XCTAssertTrue(mac.isLit)
        XCTAssertNil(mac.journal.stored)
    }
}

/// Two displays that were darkened, and the processes that should light them again.
private final class DarkMac {
    enum Failure: CaseIterable {
        case killApp, killAgent, hangApp, hangAgent, refuseConnections, disableAgent, unplugMonitor
    }

    let time = ManualTime()
    let displays = FakeDisplays(["a": 0.8, "b": 0.4])
    let journal = FakeJournal()
    private(set) lazy var guardian = FakeGuardian(displays, journal: journal, time: time)
    private(set) var app: BrightnessDimmer?
    /// What went wrong with the journal.
    private(set) var broken: String?
    private(set) var isAppWell = true
    private(set) var isAgentWell = true

    var isDark: Bool { online.allSatisfy { $0.value.level == 0 } }
    var isLit: Bool { online.allSatisfy { $0.value.level == original[$0.key] } }
    private let original: [String: Float] = ["a": 0.8, "b": 0.4]
    private var online: [String: FakeDisplays.Screen] {
        displays.screens.filter { $0.value.isOnline && original[$0.key] != nil }
    }

    init(dark: Bool = true) {
        guard dark else { return }
        openApp()
        app?.darken()
    }

    func openApp() {
        let app = BrightnessDimmer(
            control: displays, journal: journal, guardian: guardian, owner: "app"
        ) { [time] in time.schedule($0, tag: "app", $1) }
        app.restoreLeftovers()
        self.app = app
        isAppWell = true
    }

    func pass(_ seconds: TimeInterval) {
        var left = seconds
        repeat {
            check()
            time.advance(by: min(left, 0.25))
            left -= 0.25
        } while left > 0
        check()
    }

    private func check() {
        for (id, level) in original where displays.level(id) == 0 {
            if journal.stored?.displays.first(where: { $0.id == id })?.level != level {
                broken = broken ?? "the journal has no level for \(id) at \(time.now)"
            }
        }
    }

    func happen(_ failure: Failure) {
        switch failure {
        case .killApp:
            app = nil
            isAppWell = false
            time.removeAll(tagged: "app")
            guardian.appIsGone()
        case .killAgent:
            guardian.kill(respawns: guardian.isEnabled)
            isAgentWell = guardian.isEnabled && !guardian.isUnreachable
        case .hangApp:
            isAppWell = false
            guardian.isAppStopped = true
            time.suspend("app")
        case .hangAgent:
            isAgentWell = false
            guardian.isStopped = true
        case .refuseConnections:
            isAgentWell = false
            guardian.isUnreachable = true
        case .disableAgent:
            // macOS ends the agent with SIGTERM.
            isAgentWell = false
            guardian.isEnabled = false
            guardian.core?.terminate { _ in }
            guardian.kill(respawns: false)
        case .unplugMonitor:
            displays.screens["b"]?.isOnline = false
        }
    }

    func resumeApp() {
        isAppWell = true
        time.resume("app")
        guardian.isAppStopped = false
    }

    func reboot(withAgent isAgentOn: Bool) {
        happen(.killApp)
        guardian.kill(respawns: false)
        // Nobody had the time to restore anything.
        for id in original.keys { displays.screens[id]?.level = 0 }
        journal.stored = BrightnessJournal(owner: "app", displays: original.map {
            DimmedDisplay(id: $0.key, hardware: "hw-" + $0.key, level: $0.value)
        })
        guardian.isEnabled = isAgentOn
        if isAgentOn { guardian.launch() }
    }

    /// The monitor is back, and the app is opened again after whatever happened.
    func recoverEverything() {
        displays.screens["b"]?.isOnline = true
        happen(.killApp)
        guardian.isStopped = false
        guardian.isUnreachable = false
        pass(5)
        openApp()
        pass(90)
    }
}
