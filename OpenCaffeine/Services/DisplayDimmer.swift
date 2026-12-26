import Foundation
import os.log

/// Seconds since the mouse, trackpad or keyboard was last used.
struct IdleTime: Equatable {
    /// By the devices connected to this Mac.
    var hardware: TimeInterval
    /// By anyone, also over screen sharing or through another app.
    var session: TimeInterval
    /// How many such inputs there were so far, as far as known: a change is input for
    /// certain, however the times were read. `nil` where they aren't counted.
    var hardwareEvents: UInt64?
    var sessionEvents: UInt64?
    /// Counts from devices only (see `onlyDevices`) aren't comparable with the system's.
    var countsDevicesOnly = false

    /// When only real devices count, given how long ago one was last used. Automation
    /// tools post synthesized input that resets every idle counter macOS keeps, so this
    /// is the only way to tell it apart. From elsewhere counts as automation too: screen
    /// sharing hides the cover anyway.
    static func onlyDevices(_ sinceDeviceInput: TimeInterval, events: UInt64? = nil) -> IdleTime {
        let idle = max(sinceDeviceInput, 0)
        return IdleTime(
            hardware: idle, session: idle, hardwareEvents: events, sessionEvents: events, countsDevicesOnly: true
        )
    }

    /// The counts say there was input since `earlier`.
    func countsMoved(since earlier: IdleTime) -> (hardware: Bool, session: Bool) {
        func moved(_ now: UInt64?, _ then: UInt64?) -> Bool {
            guard let now, let then, countsDevicesOnly == earlier.countsDevicesOnly else { return false }
            return now != then
        }
        return (moved(hardwareEvents, earlier.hardwareEvents), moved(sessionEvents, earlier.sessionEvents))
    }
}

/// Seam over the black windows that cover every screen. The live implementation is
/// `BlackScreenCover`.
protocol ScreenCovering: AnyObject {
    /// Covers the screens there are now; call again when they change.
    func show()
    func hide()
    /// The screen is being recorded or shared right now.
    var isScreenWatched: Bool { get }
}

struct DimConditions: Equatable {
    var enabled: Bool
    var sessionActive: Bool
    var delay: TimeInterval
}

/// "Dim displays when idle": darkens every display once nobody has touched the Mac for
/// a while during a session, and lights them up again at the first input.
///
/// To macOS the displays stay on. While they are dark this holds its own display
/// assertion, whatever "Keep the screen on" says, so they don't really go to sleep. Two
/// things make them dark: the hardware brightness where macOS can set it
/// (`BrightnessDimmer`), and a black cover everywhere.
///
/// Video and presentations get no exception: other keep-awake tools can't be told
/// apart from them, and the delay is the user's choice.
///
/// Devices linked by Universal Control count as well: the displays dim once all are
/// idle, and use of any lights them again (`LinkedUseMonitor`).
///
/// "Dim Now" (`dimNow()`) darkens at once, even with the switch off, and lasts until
/// the next input.
final class DisplayDimmer {
    /// Times when darkening makes no sense, and a dark display must be lit first.
    enum Blocker {
        case displaysAsleep, macAsleep, otherUser, removal
        /// The lid is shut with no other screen in use (see `ShutLidDisplay`).
        case shutLid
    }

    /// How often to look for input while dark: quick enough to feel immediate.
    static let pollInterval: TimeInterval = 0.1
    /// How far "last used" may wobble between two looks without anyone using the Mac, on
    /// top of how long the reads took: the counters themselves are exact.
    static let inputTolerance: TimeInterval = 0.002
    /// Displays that just connected need a moment before their brightness can be trusted.
    static let settleTime: TimeInterval = 1
    static let assertionRetry: TimeInterval = 60
    /// When to look again while a linked device is being asked.
    static let linkRecheck: TimeInterval = 1
    /// Idle time after which a display kept on under a shut lid goes dark again.
    static let shutLidDelay: TimeInterval = 5
    /// While lighting up, how often to see whether the backlight is back.
    static let revealInterval: TimeInterval = 1.0 / 30
    /// The longest the cover waits for the backlight, which may be faded in by another app.
    static let revealTimeout: TimeInterval = 0.8

    /// Neither dimming nor "Dim Now" needs the input watched any more.
    var onStoppedWatching: () -> Void = {}
    /// Went dark by the delay, not on request.
    var onDimmedWhenIdle: () -> Void = {}
    private let conditions: () -> DimConditions
    private let idleTime: () -> IdleTime
    private let clock: () -> TimeInterval
    private let cover: ScreenCovering
    private let brightness: BrightnessDimmer
    private let assertion: SleepAssertionProviding
    /// Given the delay.
    private let linkedUse: (TimeInterval) -> LinkedUse
    /// The next look at the idle time, light or dark.
    private let check: Rescheduler
    private let settle: Rescheduler
    /// Takes the cover away once the backlight is back, so the screen comes on at once.
    private let reveal: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")

    private(set) var isDimmed = false
    /// Dark because of "Dim Now", not the delay: stays so until input, switch or not.
    private var dimmedOnRequest = false
    private var isCovered = false
    private var blockers: Set<Blocker> = []
    /// When darkening became possible; `nil` while it isn't. Time before doesn't count
    /// as idle, so opening the lid or starting a session gives the full delay.
    private var watchingSince: TimeInterval?
    /// The idle times when darkening or at the last look for input.
    private var lastLook = Look(idle: IdleTime(hardware: 0, session: 0), time: 0, spread: 0)

    /// The idle times, and when they were read: within `spread / 2` of `time`.
    private struct Look {
        let idle: IdleTime
        let time: TimeInterval
        let spread: TimeInterval
    }
    /// Someone is using the Mac from elsewhere, and might see the cover.
    private var usedRemotely = false

    init(
        conditions: @escaping () -> DimConditions,
        idleTime: @escaping () -> IdleTime,
        clock: @escaping () -> TimeInterval,
        cover: ScreenCovering,
        brightness: BrightnessDimmer,
        assertion: SleepAssertionProviding,
        schedule: @escaping Rescheduler.Scheduler,
        linkedUse: @escaping (TimeInterval) -> LinkedUse = { _ in .notLinked }
    ) {
        self.conditions = conditions
        self.idleTime = idleTime
        self.clock = clock
        self.cover = cover
        self.brightness = brightness
        self.assertion = assertion
        self.linkedUse = linkedUse
        self.check = Rescheduler(schedule)
        self.settle = Rescheduler(schedule)
        self.reveal = Rescheduler(schedule)
    }

    /// Call after the session, the switch or the delay changed.
    func refresh() {
        let conditions = conditions()
        let keptDark = shutLidMode == .keptUnlocked
        let wanted = (conditions.enabled || dimmedOnRequest || keptDark) && conditions.sessionActive
        guard wanted, blockers.isEmpty else {
            check.cancel()
            watchingSince = nil
            lightUp()  // ends a Dim Now too, so ask again
            // A blocker only pauses the watch, unless nothing but Dim Now wanted it.
            if !(conditions.enabled && conditions.sessionActive) { onStoppedWatching() }
            return
        }
        if watchingSince == nil { watchingSince = clock() }
        if !isDimmed { dimIfIdle() }
    }

    func block(_ blocker: Blocker) {
        blockers.insert(blocker)
        refresh()
        // A sleep or session switch can suspend the reveal timer before it hides the cover.
        if isCovered {
            reveal.cancel()
            isCovered = false
            cover.hide()
        }
    }

    func unblock(_ blocker: Blocker) {
        blockers.remove(blocker)
        refresh()
        displaysDidChange()  // some may not have taken their brightness back before
    }

    /// "Dim Now": dark right away, until the next input. Needs a session, which keeps
    /// the Mac awake while the displays are dark.
    func dimNow() {
        guard conditions().sessionActive, blockers.isEmpty else {
            return log.notice("No session, or nothing to dim; leaving the displays lit")
        }
        if watchingSince == nil { watchingSince = clock() }
        dimmedOnRequest = true
        if !isDimmed { goDark(look()) }
    }

    /// The lid is shut and nobody can see a screen (see `ShutLidMode`). A display turned
    /// off has nothing to dim, and the assertion held for dimming would keep it lit. One
    /// kept on, so the Mac doesn't lock, goes dark as with Dim Now until the lid opens,
    /// a monitor comes, or someone uses the Mac.
    func shutLidChanged(to mode: ShutLidMode) {
        let wasKeptUnlocked = shutLidMode == .keptUnlocked
        shutLidMode = mode
        switch mode {
        case .displayOff:
            block(.shutLid)
        case .keptUnlocked:
            unblock(.shutLid)
            dimNow()
        case .notAlone:
            unblock(.shutLid)
            if wasKeptUnlocked { userIsBack() }
        }
    }

    private var shutLidMode = ShutLidMode.notAlone

    /// Someone is at the Mac without having touched a key: they opened the lid.
    func userIsBack() {
        guard watchingSince != nil else { return }
        watchingSince = clock()  // the full delay from here
        lightUp()
        refresh()
    }

    /// A linked Mac was used. Dim Now and a shut lid stay dark: only this
    /// Mac's own input ends those.
    func linkedDeviceUsed() {
        guard isDimmed, !dimmedOnRequest, shutLidMode != .keptUnlocked else { return }
        log.notice("A linked device was used, so lighting the displays")
        lightUp()
        refresh()
    }

    /// A display was connected, disconnected or rearranged.
    ///
    /// While dark, a new one goes dark too. Monitors also come back by themselves (deep
    /// sleep, a KVM switch), which must not light up a room at night; somebody who did
    /// plug it in is at the Mac, and any key or touch lights everything.
    func displaysDidChange() {
        brightness.displaysDidChange()
        if isCovered { cover.show() }
        if isDimmed { brightness.forgetAbsentDisplays() }
        settle.after(Self.settleTime) { [weak self] in
            guard let self else { return }
            if isDimmed { return brightness.darken() }
            brightness.restore()
            brightness.restoreLeftovers()
        }
    }

    func appWillTerminate() {
        check.cancel()
        settle.cancel()
        reveal.cancel()
        brightness.appWillTerminate()
    }

    /// Sleeps exactly until the delay could be over, so an untouched Mac is woken once.
    private func dimIfIdle() {
        guard let watchingSince else { return }
        let sample = look()
        let idle = sample.idle
        // Under a shut lid kept unlocked, dark again soon after a key lit it.
        let delay = shutLidMode == .keptUnlocked ? Self.shutLidDelay : conditions().delay
        let remaining = delay - min(idle.hardware, clock() - watchingSince)
        guard remaining <= 0 else {
            return check.after(max(remaining, 0.5)) { [weak self] in self?.dimIfIdle() }
        }
        if let wait = waitForLinked(delay: delay) {
            return check.after(wait) { [weak self] in self?.dimIfIdle() }
        }
        goDark(sample)
        if isDimmed, shutLidMode != .keptUnlocked { onDimmedWhenIdle() }
    }

    /// How long until the linked devices could be idle too. Nobody sees a shut lid.
    private func waitForLinked(delay: TimeInterval) -> TimeInterval? {
        guard shutLidMode != .keptUnlocked else { return nil }
        switch linkedUse(delay) {
        case .notLinked: return nil
        case .pending: return Self.linkRecheck
        case .idle(let idle): return idle < delay ? max(delay - idle, 0.5) : nil
        }
    }

    private func look() -> Look {
        let before = clock()
        let idle = idleTime()
        let after = clock()
        return Look(idle: idle, time: (before + after) / 2, spread: after - before)
    }

    private func goDark(_ sample: Look) {
        do {
            try assertion.acquire()
        } catch {
            log.error("Displays stay lit, they might go to sleep: \(String(describing: error), privacy: .public)")
            dimmedOnRequest = false
            return check.after(Self.assertionRetry) { [weak self] in self?.refresh() }
        }
        isDimmed = true
        reveal.cancel()  // still covered from the last time, if the cover was waiting
        usedRemotely = false
        lastLook = sample
        log.notice("Idle, so darkening the displays")
        updateCover()
        brightness.darken()
        pollForInput()
    }

    private func pollForInput() {
        check.after(Self.pollInterval) { [weak self] in self?.lookForInput() }
    }

    private func lookForInput() {
        let sample = look()
        let idle = sample.idle
        guard idle.countsDevicesOnly == lastLook.idle.countsDevicesOnly else {
            // Another source (Input Monitoring granted or revoked): its counts say nothing
            // about the last ones, so this look is where comparing starts again. Unless
            // the new source saw input after the last look, which it can tell by time.
            let usedSince = sample.time - idle.hardware > lastLook.time + Self.inputTolerance
            lastLook = sample
            guard usedSince else { return pollForInput() }
            log.notice("Input, so lighting the displays")
            lightUp()
            return refresh()
        }
        // Input for certain where it is counted; besides, when the Mac was last used moved
        // on. Comparing idle times instead would miss input that came right after a look
        // that found the Mac just used. A slow read is placed less exactly in time, so it
        // needs a bigger step, and the counts catch what that step hides.
        let tolerance = Self.inputTolerance + (sample.spread + lastLook.spread) / 2
        let counted = idle.countsMoved(since: lastLook.idle)
        func wasUsed(_ idle: TimeInterval, before: TimeInterval) -> Bool {
            (sample.time - idle) - (lastLook.time - before) > tolerance
        }
        if counted.hardware || wasUsed(idle.hardware, before: lastLook.idle.hardware) {
            log.notice("Input, so lighting the displays")
            lightUp()
            return refresh()  // "Dim Now" is over: the switch decides again
        }
        let usedElsewhere = counted.session || wasUsed(idle.session, before: lastLook.idle.session)
        if usedElsewhere { usedRemotely = true }
        // Without input both place the same last use; the more exact one is kept, so a slow
        // read can't widen what the next look is compared with and swallow input.
        if sample.spread <= lastLook.spread || usedElsewhere {
            lastLook = sample
        }
        updateCover()
        pollForInput()
    }

    /// The cover is hidden from recordings and screen sharing, but not every way of
    /// capturing the screen respects that. So it goes away when someone is watching or
    /// working remotely; the hardware brightness, which they can't see, stays down.
    private func updateCover() {
        let wanted = !usedRemotely && !cover.isScreenWatched
        guard wanted != isCovered else { return }
        isCovered = wanted
        if wanted { cover.show() } else { cover.hide() }
    }

    private func lightUp() {
        dimmedOnRequest = false
        guard isDimmed else { return }
        isDimmed = false
        settle.cancel()
        brightness.restore()
        assertion.release()
        guard isCovered else { return }
        revealWhenBright(until: clock() + Self.revealTimeout)
    }

    /// Showing the screen while the backlight still climbs from black looks like a
    /// stutter: the content appears dim, then brightens. So the cover stays until the
    /// backlight is back, and the screen appears at full brightness in one go.
    private func revealWhenBright(until deadline: TimeInterval) {
        guard clock() < deadline, !brightness.isBright else {
            isCovered = false
            return cover.hide()
        }
        reveal.after(Self.revealInterval) { [weak self] in
            self?.revealWhenBright(until: deadline)
        }
    }
}
