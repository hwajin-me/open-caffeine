import Foundation
import os.log

/// Keeps displays dark that macOS lights for a notification while a session runs.
///
/// Once the displays sleep during a session (Display Off, the lid, a hot corner), macOS
/// still lights them for a moment when a notification arrives, and the screen may stay
/// on. A wake that comes without the user's own input is put back to sleep. Their input,
/// the lid opening or a display being connected or removed ends the watch, and so does a second
/// wake soon after one put back: that is somebody trying to get the screen on, with a
/// key the idle time doesn't count (the power button, Touch ID).
final class NotificationWakeGuard {
    /// A wake within this long of the user's input is theirs.
    static let inputWindow: TimeInterval = 3
    /// A wake this soon after one put back to sleep is left alone.
    static let insistWindow: TimeInterval = 10

    /// The running session's `CaffeineSession.starts`; `nil` when none runs.
    private let session: () -> Int?
    /// Anyone's input, the lock screen's included: not only the devices', since a tap
    /// doesn't see the lock screen. Its count catches input whose wake is told late.
    private let idleTime: () -> IdleTime
    /// The displays that are connected, asleep or not.
    private let displays: () -> Set<UInt32>
    private let display: DisplaySleeping
    private let clock: () -> TimeInterval
    private let log = Logger(subsystem: "com.opencaffeine", category: "display")

    private(set) var isWatching = false
    private var lastPutBack = -TimeInterval.infinity
    private var displaysWhenAsleep: Set<UInt32> = []
    private var watchedSession: Int?
    private var inputWhenAsleep: UInt64?

    init(
        session: @escaping () -> Int?,
        idleTime: @escaping () -> IdleTime,
        displays: @escaping () -> Set<UInt32>,
        display: DisplaySleeping,
        clock: @escaping () -> TimeInterval
    ) {
        self.session = session
        self.idleTime = idleTime
        self.displays = displays
        self.display = display
        self.clock = clock
    }

    func displaysDidSleep() {
        guard let current = session() else { return }
        if current != watchedSession { lastPutBack = -.infinity }  // a new session starts afresh
        isWatching = true
        watchedSession = current
        displaysWhenAsleep = displays()
        inputWhenAsleep = idleTime().hardwareEvents
    }

    func displaysDidWake() {
        guard isWatching else { return }
        let now = clock()
        let idle = idleTime()
        guard let current = session(), current == watchedSession,
              idle.hardware >= Self.inputWindow,
              idle.hardwareEvents == nil || idle.hardwareEvents == inputWhenAsleep,
              now - lastPutBack >= Self.insistWindow,
              displays() == displaysWhenAsleep  // a monitor plugged in or out: somebody is there
        else { return userIsBack() }
        lastPutBack = now
        log.notice("The displays woke without input, so they go back to sleep")
        do {
            try display.sleepDisplayNow()
        } catch {
            log.error("Display sleep failed: \(String(describing: error), privacy: .public)")
            userIsBack()
        }
    }

    /// The lid opened, a display was connected, or the user is otherwise back.
    func userIsBack() {
        isWatching = false
        lastPutBack = -.infinity
    }
}
