@testable import OpenCaffeine
import XCTest

/// "Dim Now", and telling device input from automation.
extension DisplayDimmerTests {
    func testTapFailureUsesSystemCountersUntilRetryAndNormalStopResetsCooldown() {
        let monitor = DeviceInputMonitor()
        XCTAssertTrue(monitor.canStart(at: 100))
        monitor.tapFailed(at: 100)
        XCTAssertFalse(monitor.canStart(at: 100.1))
        XCTAssertFalse(monitor.canStart(at: 104.99))
        XCTAssertTrue(monitor.canStart(at: 105))
        monitor.tapFailed(at: 106)
        monitor.stop()
        XCTAssertTrue(monitor.canStart(at: 106))
    }

    func testTheInputWatchEndsWhenNothingIsToBeDimmedButNotForABlocker() {
        var stops = 0
        dimmer.onStoppedWatching = { stops += 1 }
        dimmer.refresh()
        dimmer.block(.displaysAsleep)
        XCTAssertEqual(stops, 0, "only paused")
        dimmer.unblock(.displaysAsleep)
        conditions.enabled = false
        dimmer.refresh()
        XCTAssertEqual(stops, 1)
        conditions.enabled = true
        conditions.sessionActive = false
        dimmer.refresh()
        XCTAssertEqual(stops, 2)
    }

    /// With the switch off only Dim Now wanted the watch, and a blocker ends Dim Now.
    func testABlockerEndingDimNowAlsoEndsTheInputWatch() {
        var stops = 0
        dimmer.onStoppedWatching = { stops += 1 }
        conditions.enabled = false
        dimmer.dimNow()
        dimmer.block(.displaysAsleep)
        XCTAssertEqual(stops, 1)
    }

    func testDimNowDarkensAtOnceEvenWithTheSwitchOff() {
        conditions.enabled = false
        dimmer.refresh()
        dimmer.dimNow()
        assertDark()
        XCTAssertTrue(cover.isShown)
    }

    func testAfterInputTheSwitchDecidesAgain() {
        conditions.enabled = false
        dimmer.refresh()
        dimmer.dimNow()
        time.advance(by: 30)
        assertDark()
        lastInput = time.now
        time.advance(by: 0.1)
        assertLit()
        time.advance(by: 10_000)
        assertLit()
        XCTAssertNil(time.nextDelay)
    }

    func testWithTheSwitchOnTheFullDelayFollows() {
        dimmer.refresh()
        time.advance(by: 10)
        dimmer.dimNow()
        assertDark()
        lastInput = time.now
        time.advance(by: 0.1)
        assertLit()
        time.advance(by: 299)
        assertLit()
        time.advance(by: 1)
        assertDark()
    }

    func testSettingsChangesKeepItDark() {
        conditions.enabled = false
        dimmer.dimNow()
        conditions.delay = 600
        dimmer.refresh()
        assertDark()
    }

    func testNeedsASession() {
        conditions.sessionActive = false
        dimmer.dimNow()
        XCTAssertFalse(dimmer.isDimmed)
        XCTAssertEqual(displays.setCount, 0)
    }

    func testNotWhileBlocked() {
        dimmer.block(.displaysAsleep)
        dimmer.dimNow()
        XCTAssertFalse(dimmer.isDimmed)
    }

    func testTheSessionEndingLightsIt() {
        conditions.enabled = false
        dimmer.dimNow()
        conditions.sessionActive = false
        dimmer.refresh()
        time.advance(by: 1)
        assertLit()
    }

    func testDimNowWhileAlreadyDarkChangesNothing() {
        startAndDim()
        let count = displays.setCount
        dimmer.dimNow()
        assertDark()
        XCTAssertEqual(displays.setCount, count)
    }

    func testOpeningTheLidEndsItWithTheSwitchOff() {
        conditions.enabled = false
        dimmer.dimNow()
        dimmer.userIsBack()
        time.advance(by: 1)
        assertLit()
        time.advance(by: 10_000)
        assertLit()
    }

    func testWhenTheAssertionFailsItStaysLitAndIsNotRetriedWithTheSwitchOff() {
        conditions.enabled = false
        assertion.acquireError = NSError(domain: "test", code: 1)
        dimmer.dimNow()
        XCTAssertFalse(dimmer.isDimmed)
        assertion.acquireError = nil
        time.advance(by: DisplayDimmer.assertionRetry)
        XCTAssertFalse(dimmer.isDimmed)
        XCTAssertNil(time.nextDelay)
    }

    /// Dimmed just as the Mac was used: the next input must still count, though the idle
    /// time it leaves is longer than the one seen when darkening.
    func testInputRightAfterDimNowLightsTheDisplays() {
        conditions.enabled = false
        lastInput = time.now - 0.01
        dimmer.dimNow()
        assertDark()
        time.advance(by: 0.02)
        lastInput = time.now
        time.advance(by: 0.1)
        assertLit()
    }

    /// A look that took long (the main thread stalled while reading) places the last use
    /// only roughly. It must not become what the next, exact look is compared with.
    func testASlowLookDoesNotSwallowInput() {
        var offset: TimeInterval = 0  // time that passed while a read stalled
        var stall: TimeInterval = 0
        let dimmer = DisplayDimmer(
            conditions: { DimConditions(enabled: false, sessionActive: true, delay: 300) },
            idleTime: { [unowned self] in
                let now = time.now + offset
                offset += stall
                stall = 0
                return IdleTime(hardware: now - lastInput, session: now - lastInput)
            },
            clock: { [time] in time.now + offset },
            cover: cover,
            brightness: BrightnessDimmer(
                control: displays, journal: journal, guardian: guardian,
                clock: { [time] in time.now + offset }, schedule: time.schedule
            ),
            assertion: assertion,
            schedule: time.schedule
        )
        lastInput = time.now
        dimmer.dimNow()
        XCTAssertTrue(dimmer.isDimmed)
        stall = 0.3
        time.advance(by: 0.1)  // this look stalls for 0.3 s after reading
        XCTAssertTrue(dimmer.isDimmed)
        lastInput = time.now + offset - 0.2  // used during the stall
        time.advance(by: 0.1)
        XCTAssertFalse(dimmer.isDimmed)
    }

    /// Darkened with a slow read, which places the last use only roughly: input soon
    /// after it is within that uncertainty, and only the count of inputs shows it.
    func testInputHiddenByASlowFirstLookIsCounted() {
        var offset: TimeInterval = 0
        var stall: TimeInterval = 0.1  // the read when darkening is slow
        var events: UInt64 = 7
        let dimmer = DisplayDimmer(
            conditions: { DimConditions(enabled: false, sessionActive: true, delay: 300) },
            idleTime: { [unowned self] in
                let now = time.now + offset
                offset += stall
                stall = 0
                return IdleTime(
                    hardware: now - lastInput, session: now - lastInput, hardwareEvents: events, sessionEvents: events
                )
            },
            clock: { [time] in time.now + offset },
            cover: cover,
            brightness: BrightnessDimmer(
                control: displays, journal: journal, guardian: guardian,
                clock: { [time] in time.now + offset }, schedule: time.schedule
            ),
            assertion: assertion,
            schedule: time.schedule
        )
        lastInput = time.now
        dimmer.dimNow()
        XCTAssertTrue(dimmer.isDimmed)
        lastInput += 0.03
        events += 1
        time.advance(by: 0.1)
        XCTAssertFalse(dimmer.isDimmed)
    }

    /// Input Monitoring revoked while dark: the system's idle time, which automation
    /// resets, is not compared with the devices' one.
    func testSwitchingToAnotherInputSourceIsNoInput() {
        var devicesOnly = true
        var systemInput = time.now - 0.5  // automation, just now
        let dimmer = DisplayDimmer(
            conditions: { DimConditions(enabled: false, sessionActive: true, delay: 300) },
            idleTime: { [unowned self] in
                devicesOnly ? IdleTime.onlyDevices(600, events: 2) : IdleTime(
                    hardware: time.now - systemInput, session: time.now - systemInput,
                    hardwareEvents: 9, sessionEvents: 9
                )
            },
            clock: { [time] in time.now },
            cover: cover,
            brightness: BrightnessDimmer(
                control: displays, journal: journal, guardian: guardian,
                clock: { [time] in time.now }, schedule: time.schedule
            ),
            assertion: assertion,
            schedule: time.schedule
        )
        dimmer.dimNow()
        XCTAssertTrue(dimmer.isDimmed)
        devicesOnly = false
        time.advance(by: 1)
        XCTAssertTrue(dimmer.isDimmed, "a different clock, not input")
        systemInput = time.now
        time.advance(by: 1)
        XCTAssertFalse(dimmer.isDimmed, "from then on the system's input counts")
    }

    /// A key pressed after the last look, seen first by the new source, still counts.
    func testInputSeenByTheNewSourceAtTheSwitchCounts() {
        var devicesOnly = true
        var systemInput = time.now - 60
        let dimmer = DisplayDimmer(
            conditions: { DimConditions(enabled: false, sessionActive: true, delay: 300) },
            idleTime: { [unowned self] in
                devicesOnly ? IdleTime.onlyDevices(600, events: 2) : IdleTime(
                    hardware: time.now - systemInput, session: time.now - systemInput,
                    hardwareEvents: 9, sessionEvents: 9
                )
            },
            clock: { [time] in time.now },
            cover: cover,
            brightness: BrightnessDimmer(
                control: displays, journal: journal, guardian: guardian,
                clock: { [time] in time.now }, schedule: time.schedule
            ),
            assertion: assertion,
            schedule: time.schedule
        )
        dimmer.dimNow()
        time.advance(by: 0.05)
        systemInput = time.now  // the key, as the tap stops
        devicesOnly = false
        time.advance(by: 0.1)
        XCTAssertFalse(dimmer.isDimmed)
    }

    func testCountsThatArentKnownDontCount() {
        let known = IdleTime(hardware: 1, session: 1, hardwareEvents: 3, sessionEvents: 3)
        let unknown = IdleTime(hardware: 1, session: 1)
        XCTAssertFalse(known.countsMoved(since: unknown).hardware)
        XCTAssertFalse(unknown.countsMoved(since: known).session)
        let devices = IdleTime.onlyDevices(0, events: 4)
        XCTAssertFalse(devices.countsMoved(since: known).hardware, "another kind of count")
        XCTAssertTrue(devices.countsMoved(since: IdleTime.onlyDevices(0, events: 3)).hardware)
    }

    /// Two inputs close together, the first just before darkening: the second counts.
    func testInputMomentsAfterTheLastOneLightsTheDisplays() {
        conditions.enabled = false
        lastInput = time.now - 0.005
        dimmer.dimNow()
        assertDark()
        lastInput = time.now + 0.005
        time.advance(by: 0.1)
        assertLit()
    }

    // MARK: Monitors

    /// One that can't be read when it comes back is looked at again, not left lit.
    func testAReturningMonitorThatCantBeReadYetIsDarkenedOnceItCan() {
        startAndDim()
        time.advance(by: 10)
        displays.screens["c"] = FakeDisplays.Screen(level: 0.6, hardware: "hw-c", isReadable: false)
        dimmer.displaysDidChange()
        time.advance(by: 1.5)
        XCTAssertEqual(displays.level("c"), 0.6)
        displays.screens["c"]?.isReadable = true
        time.advance(by: 2)
        XCTAssertEqual(displays.level("c"), 0)
        lastInput = time.now
        time.advance(by: 2)
        XCTAssertEqual(displays.level("c"), 0.6)
    }

    /// Replugged before the displays settled, and back at full brightness: dark again, and
    /// then lit to the brightness it had before the dimming, not the full one it came back at.
    func testAMonitorRepluggedWithinAMomentGoesDarkAgain() {
        startAndDim()
        time.advance(by: 10)
        displays.screens["a"]?.isOnline = false
        dimmer.displaysDidChange()
        time.advance(by: 0.3)
        displays.screens["a"]?.isOnline = true
        displays.screens["a"]?.level = 1
        dimmer.displaysDidChange()
        time.advance(by: 5)
        XCTAssertEqual(displays.level("a"), 0)
        lastInput = time.now
        time.advance(by: 0.1)
        time.advance(by: 1)
        XCTAssertEqual(displays.level("a"), 0.8)  // the last level before the dimming
    }

    // MARK: Automation

    func testOnlyDeviceInputCounts() {
        XCTAssertEqual(IdleTime.onlyDevices(400).hardware, 400)
        XCTAssertEqual(IdleTime.onlyDevices(400).session, 400)
        XCTAssertEqual(IdleTime.onlyDevices(-1).hardware, 0)
        XCTAssertTrue(IdleTime.onlyDevices(1).countsDevicesOnly)
    }
}

/// Universal Control in use: the delay must not darken, a click still does.
final class DisplayDimmerUniversalControlTests: XCTestCase {
    private let time = ManualTime()
    private var isLinked = true
    private var looks = 0
    private var delay: TimeInterval = 300
    private var lastInput: TimeInterval = 0
    private let displays = FakeDisplays(["a": 0.8])
    private let journal = FakeJournal()

    private func makeDimmer() -> DisplayDimmer {
        lastInput = time.now
        let dimmer = DisplayDimmer(
            conditions: { [unowned self] in DimConditions(enabled: true, sessionActive: true, delay: delay) },
            idleTime: { [unowned self] in
                IdleTime(hardware: time.now - lastInput, session: time.now - lastInput)
            },
            clock: { [time] in time.now },
            cover: FakeCover(),
            brightness: BrightnessDimmer(
                control: displays, journal: journal,
                guardian: FakeGuardian(displays, journal: journal, time: time),
                clock: { [time] in time.now }, schedule: time.schedule
            ),
            assertion: MockSleepAssertion(),
            schedule: time.schedule,
            isLinked: { [unowned self] in
                looks += 1
                return isLinked
            }
        )
        dimmer.refresh()
        return dimmer
    }

    func testStaysLitWhileLinkedAndDimsAboutADelayAfterwards() {
        let dimmer = makeDimmer()
        time.advance(by: 895)
        XCTAssertFalse(dimmer.isDimmed)
        isLinked = false
        time.advance(by: 300 - DisplayDimmer.linkRecheck - 1)
        XCTAssertFalse(dimmer.isDimmed, "not right after the link ended")
        time.advance(by: DisplayDimmer.linkRecheck + 2)
        XCTAssertTrue(dimmer.isDimmed)
    }

    func testALinkThatDropsForAMomentDoesNotDarken() {
        let dimmer = makeDimmer()
        time.advance(by: 400)
        isLinked = false
        time.advance(by: 60)
        isLinked = true
        time.advance(by: 900)
        XCTAssertFalse(dimmer.isDimmed)
    }

    func testAShortDelayAlsoLeavesTimeForALinkThatDropsForAMoment() {
        delay = 30
        let dimmer = makeDimmer()
        time.advance(by: 59)
        isLinked = false
        time.advance(by: 2)  // down across the look at 60 s, a whole delay after the first
        XCTAssertFalse(dimmer.isDimmed)
        isLinked = true
        time.advance(by: 120)
        XCTAssertFalse(dimmer.isDimmed)
    }

    /// The other Mac may wake by itself at night.
    func testALinkAloneDoesNotLightADarkDisplay() {
        isLinked = false
        let dimmer = makeDimmer()
        time.advance(by: 301)
        isLinked = true
        time.advance(by: 60)
        XCTAssertTrue(dimmer.isDimmed)
        lastInput = time.now
        time.advance(by: 1)
        XCTAssertFalse(dimmer.isDimmed)
    }

    func testAnUnlinkedMacIsNotWokenToLookForALink() {
        isLinked = false
        looks = 0
        let dimmer = makeDimmer()
        time.advance(by: 299)
        XCTAssertFalse(dimmer.isDimmed)
        XCTAssertEqual(looks, 0)
    }

    func testDimNowStillDarkensWhileLinked() {
        let dimmer = makeDimmer()
        dimmer.dimNow()
        time.advance(by: 1)
        XCTAssertTrue(dimmer.isDimmed)
    }

    func testAShutLidKeptUnlockedGoesDarkAgainWhileLinked() {
        let dimmer = makeDimmer()
        dimmer.shutLidChanged(to: .keptUnlocked)
        time.advance(by: 1)
        lastInput = time.now
        time.advance(by: 1)
        XCTAssertFalse(dimmer.isDimmed)
        time.advance(by: DisplayDimmer.shutLidDelay)
        XCTAssertTrue(dimmer.isDimmed)
    }
}
