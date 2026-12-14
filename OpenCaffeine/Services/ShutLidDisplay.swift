import Foundation
import os.log

struct ShutLidConditions: Equatable {
    var lidIsShut: Bool
    var externalDisplayInUse: Bool
    /// Lid mode keeps the Mac running; otherwise it sleeps, and its display with it.
    var keepsMacAwake: Bool
    /// Some display is lit, as macOS sees it.
    var isLit: Bool

    var isAlone: Bool { lidIsShut && !externalDisplayInUse && keepsMacAwake }
}

/// Keeps the built-in display from glowing under a shut lid while lid mode keeps the
/// Mac running and no other screen is in use.
///
/// It looks at the situation, not at the lid closing: the same holds when the monitor
/// is unplugged later, when something wakes the display, or when lid mode starts with
/// the lid already shut. While it holds
/// - `onChange(true)` has the app drop its display assertions, so a display that does
///   get woken goes off by itself as set in System Settings, and
/// - a lit display is turned off, but ever more rarely (5 s, 10 s … 5 min) if
///   something keeps waking it, so the two never chase each other.
final class ShutLidDisplay {
    /// A monitor may drop out for a moment (a dock resetting, the Mac waking), and
    /// turning the displays off then would leave its user in the dark.
    static let settleTime: TimeInterval = 2
    static let firstPause: TimeInterval = 5
    static let longestPause: TimeInterval = 300

    private let conditions: () -> ShutLidConditions
    private let display: DisplaySleeping
    private let clock: () -> TimeInterval
    private let onChange: (Bool) -> Void
    private let settle: Rescheduler
    private let check: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "lid")

    /// The lid is shut, the Mac runs, and nobody can see a screen.
    private(set) var isAlone = false
    private var pause = firstPause
    private var nextTry: TimeInterval = 0

    init(
        conditions: @escaping () -> ShutLidConditions,
        display: DisplaySleeping,
        clock: @escaping () -> TimeInterval,
        schedule: @escaping Rescheduler.Scheduler,
        onChange: @escaping (Bool) -> Void
    ) {
        self.conditions = conditions
        self.display = display
        self.clock = clock
        self.onChange = onChange
        settle = Rescheduler(schedule)
        check = Rescheduler(schedule)
    }

    /// Call when the lid moved, or lid mode started or ended.
    func refresh() {
        let conditions = conditions()
        if conditions.isAlone != isAlone {
            isAlone = conditions.isAlone
            pause = Self.firstPause
            nextTry = clock()
            check.cancel()
            onChange(isAlone)
            // A monitor came while the displays were off because nobody could see one.
            // (Opening the lid lights the built-in display without any help.)
            if conditions.lidIsShut, conditions.externalDisplayInUse, !conditions.isLit { display.wakeDisplays() }
        }
        if isAlone, conditions.isLit { turnOff() }
    }

    /// Call when displays came, went or woke up. A screen that is back counts at once,
    /// one that is gone only if it stays gone.
    func displaysDidChange() {
        if isAlone { refresh() }
        settle.after(Self.settleTime) { [weak self] in self?.refresh() }
    }

    private func turnOff() {
        let wait = nextTry - clock()
        if wait <= 0 {
            log.notice("Lid shut and no other screen in use; turning the display off")
            do {
                try display.sleepDisplayNow()
            } catch {
                log.error("Turning the display off failed: \(String(describing: error), privacy: .public)")
            }
            // Nothing woke it for a good while: what comes now is a new occurrence.
            if -wait > Self.longestPause { pause = Self.firstPause }
            nextTry = clock() + pause
            pause = min(pause * 2, Self.longestPause)
        }
        // Looks whether it worked. Once the display is off nothing is scheduled.
        check.after(nextTry - clock()) { [weak self] in self?.refresh() }
    }
}
