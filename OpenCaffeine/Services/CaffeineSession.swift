import Combine
import Foundation
import os.log

/// A keep-awake session and the assertion behind it.
///
/// A session lasts its length in real time, counting time the Mac spends asleep and
/// ignoring changes to the date and time: neither a forward nor a backward jump
/// shortens or extends it. `startedAt` is only for showing the countdown, and moves
/// along with the clock to keep that right.
final class CaffeineSession: ObservableObject {
    /// Longest a timed session may get by extending it; the same as for a custom one.
    static let maxLength = TimeInterval(CustomDurationParser.maxMinutes * 60)

    @Published private(set) var state: SessionState = .idle
    /// Counts the starts, so something asked for during one session can tell it from the next.
    private(set) var starts = 0
    /// The removal wait pumps the run loop, including global hot keys.
    var removalInProgress = false

    private let assertion: SleepAssertionProviding
    private let clock: () -> Date
    /// Seconds that keep counting during sleep and don't follow the date and time.
    private let elapsedClock: () -> TimeInterval
    private var startedElapsed: TimeInterval = 0
    private let log = Logger(subsystem: "com.opencaffeine", category: "session")
    private var expiryTimer: Timer?
    private var displayPreference: AnyCancellable?
    private let retry: Rescheduler
    private var retryDelay: TimeInterval = 1

    enum StopReason {
        case userRequested
        case expired
        case lowBattery
    }

    init(
        assertion: SleepAssertionProviding,
        clock: @escaping () -> Date = Date.init,
        elapsedClock: @escaping () -> TimeInterval = CaffeineSession.realTime,
        schedule: @escaping Rescheduler.Scheduler = scheduleOnMainRunLoop
    ) {
        self.assertion = assertion
        retry = Rescheduler(schedule)
        self.clock = clock
        self.elapsedClock = elapsedClock
    }

    /// Seconds since boot, time asleep included. The same in every process.
    static func realTime() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    deinit { stop(reason: .userRequested) }

    /// Starts a session, or switches a running one to `duration`. If it throws, a
    /// running session carries on unchanged, still backed by its assertion.
    /// - Parameter elapsed: How much of `duration` is over already, for a session that
    ///   goes on after an update.
    func start(_ duration: CaffeineDuration, elapsed: TimeInterval = 0) throws {
        try assertion.acquire()
        clearRetry()
        starts += 1
        startedElapsed = elapsedClock() - elapsed
        state = .active(duration: duration, startedAt: clock().addingTimeInterval(-elapsed))
        scheduleExpiry(after: duration.timeInterval.map { $0 - elapsed })
        log.notice("Session started: \(duration.displayName, privacy: .public)")
    }

    func stop(reason: StopReason = .userRequested) {
        guard state.isActive else { return }
        expiryTimer?.invalidate()
        expiryTimer = nil
        clearRetry()
        assertion.release()
        state = .idle
        log.notice("Session stopped: \(String(describing: reason), privacy: .public)")
    }

    /// The running session, to go on with it in another process.
    var resumable: ResumableSession? {
        guard case .active(let duration, _) = state else { return nil }
        return ResumableSession(duration: duration, elapsed: elapsed)
    }

    /// Whether `extend(by:)` would do anything: a timed session is running and is not
    /// at `maxLength` yet.
    var canExtend: Bool {
        guard case .active(let duration, _) = state, let length = duration.timeInterval else { return false }
        return length < Self.maxLength
    }

    /// Makes the running timed session `seconds` longer, up to `maxLength` in total.
    /// The start stays, so the progress ring shows the time left of the new length.
    /// The assertion is untouched. Does nothing for Forever or when idle.
    /// - Returns: whether the session got longer.
    @discardableResult
    func extend(by seconds: TimeInterval) -> Bool {
        reevaluate()  // it may have run out while the Mac slept
        guard seconds > 0, canExtend,
              case .active(let duration, let startedAt) = state,
              let length = duration.timeInterval else { return false }
        let newLength = min(length + seconds, Self.maxLength)
        state = .active(duration: .custom(seconds: newLength), startedAt: startedAt)
        scheduleExpiry(after: newLength - elapsed)
        log.notice("Session extended to \(newLength, format: .fixed(precision: 0)) s")
        return true
    }

    /// Call after the Mac wakes or its clock is changed: the expiry timer stands still
    /// during sleep, and the countdown follows the clock. Ends a session that ran out,
    /// otherwise puts the timer and the countdown right.
    func reevaluate() {
        guard case .active(let duration, _) = state, let length = duration.timeInterval else { return }
        let elapsed = elapsed
        guard elapsed < length else { return stop(reason: .expired) }
        state = .active(duration: duration, startedAt: clock().addingTimeInterval(-elapsed))
        scheduleExpiry(after: length - elapsed)
    }

    private var elapsed: TimeInterval { elapsedClock() - startedElapsed }

    /// Follow the effective preference even while AppKit is tracking a menu.
    func observeDisplayPreference(_ settings: AppSettings) {
        displayPreference = settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .map { settings.requiresAwakeDisplay }
            .prepend(settings.requiresAwakeDisplay)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.reapplyAssertionIfActive() }
    }

    private func clearRetry() {
        retry.cancel()
        retryDelay = 1
    }

    /// Re-acquires the assertion in place so a changed keep-display-awake preference
    /// takes effect on a running session. State and any expiry timer are preserved.
    /// If that fails the old assertion is still held, so the session carries on with it:
    /// ending it could put a Mac with its lid shut to sleep over a display preference.
    func reapplyAssertionIfActive() {
        guard state.isActive else { return }
        do {
            try assertion.acquire()
            clearRetry()
            log.notice("Re-applied sleep assertion")
        } catch {
            // Re-read the live kind on retry. The lid or active profile may have changed.
            retry.after(retryDelay) { [weak self] in self?.reapplyAssertionIfActive() }
            retryDelay = min(60, retryDelay * 2)
            log.error("Re-acquire failed, keeping the old one: \(String(describing: error), privacy: .public)")
        }
    }

    /// - Parameter interval: `nil` for no expiry.
    private func scheduleExpiry(after interval: TimeInterval?) {
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            self?.stop(reason: .expired)
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }
}
