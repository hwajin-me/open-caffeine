import Foundation
import os.log

struct ShutLidConditions: Equatable {
    var lidIsShut: Bool
    var externalDisplayInUse: Bool
    /// Lid mode keeps the Mac running; otherwise it sleeps, and its display with it.
    var keepsMacAwake: Bool
    /// Some display is lit, as macOS sees it.
    var isLit: Bool
    /// "Don't lock with the lid closed": the display is darkened, not turned off.
    var staysUnlocked = false
    var onConsole = true

    var isAlone: Bool { lidIsShut && !externalDisplayInUse && keepsMacAwake }

    var mode: ShutLidMode {
        guard isAlone else { return .notAlone }
        return staysUnlocked ? .keptUnlocked : .displayOff
    }
}

/// What happens to the display under a shut lid that nobody can see.
enum ShutLidMode: Equatable {
    /// The lid is open, another screen is in use, or the Mac may sleep.
    case notAlone
    /// Turned off, as the lid would have done.
    case displayOff
    /// Kept on but dark. Turning a display off locks the Mac when System Settings asks
    /// for the password right away; closing the lid alone doesn't.
    case keptUnlocked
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
///
/// With "Don't lock with the lid closed" the display is left on instead (`keptUnlocked`),
/// and the app keeps it awake and darkens it; see `ShutLidMode`.
final class ShutLidDisplay {
    /// A monitor may drop out for a moment (a dock resetting, the Mac waking), and
    /// turning the displays off then would leave its user in the dark.
    static let settleTime: TimeInterval = 2
    static let firstPause: TimeInterval = 5
    static let longestPause: TimeInterval = 300

    private let conditions: () -> ShutLidConditions
    private let display: DisplaySleeping
    private let panel: ClosedLidPanel?
    private let clock: () -> TimeInterval
    private let onChange: (ShutLidMode) -> Void
    private let settle: Rescheduler
    private var refreshing = false
    private var refreshAgain = false
    private let panelRetry: Rescheduler
    private var retryDelay: TimeInterval = 0.5
    private let check: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "lid")

    private(set) var mode = ShutLidMode.notAlone
    /// The lid is shut, the Mac runs, and nobody can see a screen.
    var isAlone: Bool { mode != .notAlone }
    private var pause = firstPause
    private var nextTry: TimeInterval = 0

    init(
        conditions: @escaping () -> ShutLidConditions,
        display: DisplaySleeping,
        panel: ClosedLidPanel? = nil,
        clock: @escaping () -> TimeInterval,
        schedule: @escaping Rescheduler.Scheduler,
        onChange: @escaping (ShutLidMode) -> Void
    ) {
        self.conditions = conditions
        self.panel = panel
        self.display = display
        self.clock = clock
        self.onChange = onChange
        settle = Rescheduler(schedule)
        panelRetry = Rescheduler(schedule)
        check = Rescheduler(schedule)
    }

    /// Call when the lid moved, or lid mode started or ended.
    func refresh() {
        guard !refreshing else {
            refreshAgain = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        var conditions = conditions()
        let disable = conditions.lidIsShut && conditions.externalDisplayInUse
            && conditions.keepsMacAwake && conditions.onConsole
        if panel?.update(disable: disable) == false {
            panelRetry.after(retryDelay) { [weak self] in self?.refresh() }
            retryDelay = min(30, retryDelay * 2)
        } else {
            panelRetry.cancel()
            retryDelay = 0.5
        }
        if refreshAgain {
            refreshAgain = false
            settle.after(0) { [weak self] in self?.refresh() }
            return
        }
        if panel?.changed == true { conditions = self.conditions() }
        if conditions.mode != mode {
            let wasAlone = isAlone
            mode = conditions.mode
            pause = Self.firstPause
            nextTry = clock()
            check.cancel()
            onChange(mode)
            // A monitor came while the displays were off because nobody could see one.
            // (Opening the lid lights the built-in display without any help.)
            if wasAlone, !isAlone, conditions.lidIsShut, conditions.externalDisplayInUse, !conditions.isLit {
                display.wakeDisplays()
            }
        }
        if mode == .displayOff, conditions.isLit { turnOff() }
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

/// Only restore a panel we disabled. An offline panel can disappear from the display list.
final class ClosedLidPanel {
    private let hasMonitor: () -> Bool
    private(set) var changed = false
    private let candidate: () -> UInt32?
    private let configure: (UInt32, Bool) -> Bool
    private var disabled: UInt32?

    init(hasMonitor: @escaping () -> Bool, candidate: @escaping () -> UInt32?,
         configure: @escaping (UInt32, Bool) -> Bool) {
        self.hasMonitor = hasMonitor
        self.candidate = candidate
        self.configure = configure
    }

    func update(disable: Bool) -> Bool {
        changed = false
        if disable && hasMonitor() {
            guard let id = candidate() else { return true }
            guard configure(id, false) else { return false }
            changed = true
            disabled = id
        } else if let id = disabled {
            guard configure(id, true) else { return false }
            changed = true
            disabled = nil
        }
        return true
    }
}
