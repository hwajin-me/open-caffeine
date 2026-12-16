@testable import OpenCaffeine
import XCTest

/// Runs every event in every situation through the real session, `LidSleepController`,
/// `SleepHelperCore`, `ShutLidDisplay` and `DisplayDimmer`, on a Mac made of variables,
/// and checks what must hold afterwards whatever happened.
final class LidSimulationTests: XCTestCase {
    func testEveryEventInEverySituation() {
        var count = 0
        for shut in [false, true] {
            for screen in LidTestMac.Screen.allCases {
                for onPower in [false, true] {
                    for lidMode in [false, true] {
                        for dims in [false, true] {
                            for unlocked in [false, true] {
                                for event in LidTestMac.Event.allCases {
                                    let mac = LidTestMac(
                                        screen: screen, onPower: onPower, lidMode: lidMode, dims: dims,
                                        staysUnlocked: unlocked
                                    )
                                    if shut { mac.perform(.moveLid) }
                                    mac.settle()
                                    let name = "shut \(shut), \(screen), AC \(onPower), lid mode \(lidMode), "
                                        + "dims \(dims), unlocked \(unlocked)"
                                    check(mac, "\(name), before")
                                    mac.perform(event)
                                    mac.settle()
                                    check(mac, "\(name), \(event)")
                                    count += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(count, 2 * 3 * 2 * 2 * 2 * 2 * LidTestMac.Event.allCases.count)
    }

    private func check(_ mac: LidTestMac, _ name: String) {
        let held = mac.appIsAlive && mac.session.state.isActive && mac.lidMode
        XCTAssertEqual(mac.control.disabled, held, "sleep disabled exactly while wanted: \(name)")
        XCTAssertEqual(mac.control.hasMarker, held, "marker: \(name)")
        XCTAssertEqual(mac.isAsleep, mac.isShut && !held && !mac.inClosedDisplayMode, "asleep: \(name)")
        guard !mac.isAsleep else { return }
        if mac.isShut, mac.screen != .monitor, mac.staysUnlocked {
            // Kept on, so the Mac doesn't lock, and dark. Once the app is gone the lid
            // alone keeps the panel dark; the guard has its brightness back.
            XCTAssertTrue(mac.isLit, "turned off, which locks the Mac: \(name)")
            if mac.appIsAlive { XCTAssertEqual(mac.displays.level("a"), 0, "glowing under the lid: \(name)") }
        } else if mac.isShut, mac.screen != .monitor {
            XCTAssertFalse(mac.isLit, "glowing under the lid: \(name)")
        } else {
            XCTAssertTrue(mac.isLit, "turned off under somebody's eyes: \(name)")
        }
        if !mac.dimmer.isDimmed || !mac.appIsAlive, !(mac.isShut && mac.staysUnlocked && mac.appIsAlive) {
            XCTAssertEqual(mac.displays.level("a"), 0.8, "left dark: \(name)")
        }
    }
}

/// A MacBook with one built-in display and maybe another screen.
private final class LidTestMac {
    enum Screen: CaseIterable {
        case none, monitor, virtual
    }

    enum Event: CaseIterable {
        case nothing, moveLid, moveLidTwice, changeScreen, changePower, stopSession, stopAndStart, switchLidMode
        case wakeDisplay, killApp, killHelper, killAppAndHelper, killAppAndGuard, quitForUpdate, deleteApp
    }

    let time = ManualTime()
    let control = FakeSleepControl()
    let displays = FakeDisplays(["a": 0.8])
    let journal = FakeJournal()
    private lazy var guardian = FakeGuardian(displays, journal: journal, time: time)
    private var core: SleepHelperCore!
    private var connection = 1
    private(set) var isShut = false
    private(set) var isLit = true
    private(set) var isAsleep = false
    private(set) var appIsAlive = true
    private(set) var screen: Screen
    private(set) var lidMode: Bool
    private var onPower: Bool
    private let dims: Bool
    let staysUnlocked: Bool
    private var lastInput: TimeInterval

    var inClosedDisplayMode: Bool { isShut && screen == .monitor && onPower }

    lazy var session = CaffeineSession(assertion: MockSleepAssertion(), elapsedClock: { [unowned self] in time.now })
    private lazy var lid = LidSleepController(
        conditions: { [unowned self] in
            LidSleepConditions(
                enabled: lidMode,
                sessionActive: session.state.isActive,
                helperApproved: true,
                power: PowerStatus(onBattery: !onPower, batteryPercent: 80),
                thermal: .nominal
            )
        },
        helperIsApproved: { true },
        helper: self,
        system: self,
        closedLidShouldSleep: { [unowned self] in clamshell.shouldSleep },
        sleepDisabledNow: { [unowned self] in control.disabled },
        schedule: time.schedule
    )
    private lazy var shutLid = ShutLidDisplay(
        conditions: { [unowned self] in
            let others = screen == .none ? [] : [OnlineDisplay(isBuiltIn: false)]
            return ShutLidConditions(
                lidIsShut: isShut,
                externalDisplayInUse: ExternalDisplays.inUse(
                    online: [OnlineDisplay(isBuiltIn: true)] + others, monitorAttached: screen == .monitor
                ),
                keepsMacAwake: lid.state.keepsMacAwake,
                isLit: isLit,
                staysUnlocked: staysUnlocked
            )
        },
        display: self,
        clock: { [unowned self] in time.now },
        schedule: time.schedule,
        onChange: { [unowned self] in dimmer.shutLidChanged(to: $0) }
    )
    lazy var dimmer = DisplayDimmer(
        conditions: { [unowned self] in
            DimConditions(enabled: dims, sessionActive: session.state.isActive, delay: 60)
        },
        idleTime: { [unowned self] in IdleTime(hardware: time.now - lastInput, session: time.now - lastInput) },
        clock: { [unowned self] in time.now },
        cover: FakeCover(),
        brightness: BrightnessDimmer(
            control: displays, journal: journal, guardian: guardian, owner: "app", clock: { [time] in time.now },
            schedule: time.schedule
        ),
        assertion: MockSleepAssertion(),
        schedule: time.schedule
    )

    init(screen: Screen, onPower: Bool, lidMode: Bool, dims: Bool, staysUnlocked: Bool) {
        self.screen = screen
        self.onPower = onPower
        self.lidMode = lidMode
        self.dims = dims
        self.staysUnlocked = staysUnlocked
        lastInput = time.now
        startHelper()
        core.connectionOpened()
        try? session.start(.forever)
        appNotices()
    }

    func settle() { time.advance(by: 90) }

    // One case per event.
    func perform(_ event: Event) { // swiftlint:disable:this cyclomatic_complexity
        if isAsleep, event != .moveLid { return }  // nothing runs
        switch event {
        case .nothing: break
        case .moveLid: moveLid()
        case .moveLidTwice:
            moveLid()
            moveLid()
        case .changeScreen:
            screen = screen == .monitor ? .none : .monitor
            if appIsAlive { shutLid.displaysDidChange() }
            kernelLooksAtTheLid()
        case .changePower:
            onPower.toggle()
            appNotices()
            kernelLooksAtTheLid()
        case .stopSession:
            session.stop()
            appNotices()
        case .stopAndStart:
            session.stop()
            appNotices()
            try? session.start(.minutes(30))
            appNotices()
        case .switchLidMode:
            lidMode.toggle()
            appNotices()
            kernelLooksAtTheLid()
        case .wakeDisplay:
            lastInput = time.now
            isLit = true
            shutLid.displaysDidChange()
        default: kill(event)
        }
    }

    private func kill(_ event: Event) {
        if event == .quitForUpdate { core.expectRelaunch(of: connection) }
        if event == .killHelper || event == .killAppAndHelper { startHelper() }
        if event == .killHelper {
            core.connectionOpened()
            connection += 1
            lid.helperInterrupted()
            return
        }
        if event == .killAppAndGuard { guardian.kill() }
        appIsAlive = false
        time.removeAll(keeping: [helperWork, "agent", "launchd"])
        if event == .deleteApp {
            core.appWasDeleted()
        } else if event != .killAppAndHelper {
            core.connectionClosed(connection)
        }
        guardian.appIsGone()
    }

    private func moveLid() {
        isShut.toggle()
        isAsleep = false
        if !isShut { isLit = true }
        kernelLooksAtTheLid()
        guard appIsAlive, !isAsleep else { return }
        shutLid.refresh()
        if !isShut { dimmer.userIsBack() }
    }

    private func appNotices() {
        guard appIsAlive else { return }
        lid.refresh()
        shutLid.refresh()
        dimmer.refresh()
    }

    private var clamshell: Clamshell {
        Clamshell(
            closed: isShut, causesSleep: true, externalDisplayConnected: screen == .monitor, onACPower: onPower
        )
    }

    /// macOS itself decides when the lid, the displays or the power change.
    private func kernelLooksAtTheLid() {
        if clamshell.shouldSleep, !control.disabled { isAsleep = true }
    }

    // MARK: The helper process

    private static let helperTag = "helper"
    private var helperWork: String { Self.helperTag }

    private func startHelper() {
        core = SleepHelperCore(control: control, retryInterval: 5, lidGrace: 5) { [time] delay, work in
            time.schedule(delay, tag: Self.helperTag, work)
        }
        time.removeAll(tagged: Self.helperTag)
        control.onLidCheck = { [unowned self] in if clamshell.shouldSleep { isAsleep = true } }
        core.recover()
    }
}

extension LidTestMac: SleepDisabling, SystemSleeping, DisplaySleeping {
    func setSleepDisabled(_ disabled: Bool, completion: @escaping (Bool) -> Void) {
        completion(core.request(disabled, by: connection))
    }

    func recover(reregister: Bool) {}  // replies come right away: nothing to time out

    func sleepNow() throws { isAsleep = true }
    func sleepDisplayNow() throws { isLit = false }
    func wakeDisplays() { isLit = true }
}
