import Foundation
import os.log

/// Seconds since the mouse, trackpad or keyboard was last used.
struct IdleTime: Equatable {
    /// By the devices connected to this Mac.
    var hardware: TimeInterval
    /// By anyone, also over screen sharing or through another app.
    var session: TimeInterval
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
final class DisplayDimmer {
    /// Times when darkening makes no sense, and a dark display must be lit first.
    enum Blocker {
        case displaysAsleep, macAsleep, otherUser
        /// The lid is shut with no other screen in use (see `ShutLidDisplay`).
        case shutLid
    }

    /// How often to look for input while dark: quick enough to feel immediate.
    static let pollInterval: TimeInterval = 0.1
    /// Displays that just connected need a moment before their brightness can be trusted.
    static let settleTime: TimeInterval = 1
    static let assertionRetry: TimeInterval = 60
    /// While lighting up, how often to see whether the backlight is back.
    static let revealInterval: TimeInterval = 1.0 / 60
    /// The longest the cover waits for the backlight, which may be faded in by another app.
    static let revealTimeout: TimeInterval = 0.8

    private let conditions: () -> DimConditions
    private let idleTime: () -> IdleTime
    private let clock: () -> TimeInterval
    private let cover: ScreenCovering
    private let brightness: BrightnessDimmer
    private let assertion: SleepAssertionProviding
    /// The next look at the idle time, light or dark.
    private let check: Rescheduler
    private let settle: Rescheduler
    /// Takes the cover away once the backlight is back, so the screen comes on at once.
    private let reveal: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")

    private(set) var isDimmed = false
    private var isCovered = false
    private var blockers: Set<Blocker> = []
    /// When darkening became possible; `nil` while it isn't. Time before doesn't count
    /// as idle, so opening the lid or starting a session gives the full delay.
    private var watchingSince: TimeInterval?
    private var lastIdle = IdleTime(hardware: 0, session: 0)
    /// Someone is using the Mac from elsewhere, and might see the cover.
    private var usedRemotely = false

    init(
        conditions: @escaping () -> DimConditions,
        idleTime: @escaping () -> IdleTime,
        clock: @escaping () -> TimeInterval,
        cover: ScreenCovering,
        brightness: BrightnessDimmer,
        assertion: SleepAssertionProviding,
        schedule: @escaping Rescheduler.Scheduler
    ) {
        self.conditions = conditions
        self.idleTime = idleTime
        self.clock = clock
        self.cover = cover
        self.brightness = brightness
        self.assertion = assertion
        self.check = Rescheduler(schedule)
        self.settle = Rescheduler(schedule)
        self.reveal = Rescheduler(schedule)
    }

    /// Call after the session, the switch or the delay changed.
    func refresh() {
        let conditions = conditions()
        guard conditions.enabled, conditions.sessionActive, blockers.isEmpty else {
            check.cancel()
            watchingSince = nil
            return lightUp()
        }
        if watchingSince == nil { watchingSince = clock() }
        if !isDimmed { dimIfIdle() }
    }

    func block(_ blocker: Blocker) {
        blockers.insert(blocker)
        refresh()
    }

    func unblock(_ blocker: Blocker) {
        blockers.remove(blocker)
        refresh()
        displaysDidChange()  // some may not have taken their brightness back before
    }

    /// Someone is at the Mac without having touched a key: they opened the lid.
    func userIsBack() {
        guard watchingSince != nil else { return }
        watchingSince = clock()  // the full delay from here
        lightUp()
        dimIfIdle()
    }

    /// A display was connected, disconnected or rearranged.
    ///
    /// While dark, a new one goes dark too. Monitors also come back by themselves (deep
    /// sleep, a KVM switch), which must not light up a room at night; somebody who did
    /// plug it in is at the Mac, and any key or touch lights everything.
    func displaysDidChange() {
        if isCovered { cover.show() }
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
        let idle = idleTime()
        let remaining = conditions().delay - min(idle.hardware, clock() - watchingSince)
        guard remaining <= 0 else {
            return check.after(max(remaining, 0.5)) { [weak self] in self?.dimIfIdle() }
        }
        do {
            try assertion.acquire()
        } catch {
            log.error("Displays stay lit, they might go to sleep: \(String(describing: error), privacy: .public)")
            return check.after(Self.assertionRetry) { [weak self] in self?.dimIfIdle() }
        }
        isDimmed = true
        reveal.cancel()  // still covered from the last time, if the cover was waiting
        usedRemotely = false
        lastIdle = idle
        log.notice("Idle, so darkening the displays")
        updateCover()
        brightness.darken()
        pollForInput()
    }

    private func pollForInput() {
        check.after(Self.pollInterval) { [weak self] in self?.lookForInput() }
    }

    private func lookForInput() {
        let idle = idleTime()
        // Idle time only ever grows, unless there was input.
        if idle.hardware < lastIdle.hardware {
            log.notice("Input, so lighting the displays")
            lightUp()
            return dimIfIdle()
        }
        if idle.session < lastIdle.session { usedRemotely = true }
        lastIdle = idle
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
