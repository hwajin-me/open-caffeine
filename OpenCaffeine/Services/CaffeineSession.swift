import Combine
import Foundation
import os.log

final class CaffeineSession: ObservableObject {
    @Published private(set) var state: SessionState = .idle

    private let assertion: SleepAssertionProviding
    private let clock: () -> Date
    private let log = Logger(subsystem: "com.opencaffeine", category: "session")
    private var expiryTimer: Timer?

    enum StopReason {
        case userRequested
        case expired
        case lowBattery
    }

    init(assertion: SleepAssertionProviding, clock: @escaping () -> Date = Date.init) {
        self.assertion = assertion
        self.clock = clock
    }

    deinit { stop(reason: .userRequested) }

    /// Starts a session, or switches a running one to `duration`. If it throws, a
    /// running session carries on unchanged, still backed by its assertion.
    func start(_ duration: CaffeineDuration) throws {
        try assertion.acquire()
        let newState = SessionState.active(duration: duration, startedAt: clock())
        state = newState
        scheduleExpiry(for: duration)
        log.notice("Session started: \(duration.displayName, privacy: .public)")
    }

    func stop(reason: StopReason = .userRequested) {
        guard state.isActive else { return }
        expiryTimer?.invalidate()
        expiryTimer = nil
        assertion.release()
        state = .idle
        log.notice("Session stopped: \(String(describing: reason), privacy: .public)")
    }

    /// Re-acquires the assertion in place so a changed keep-display-awake preference
    /// takes effect on a running session. State and any expiry timer are preserved.
    /// If that fails the old assertion is still held, so the session carries on with it:
    /// ending it could put a Mac with its lid shut to sleep over a display preference.
    func reapplyAssertionIfActive() {
        guard state.isActive else { return }
        do {
            try assertion.acquire()
            log.notice("Re-applied sleep assertion")
        } catch {
            log.error("Re-acquire failed, keeping the old one: \(String(describing: error), privacy: .public)")
        }
    }

    private func scheduleExpiry(for duration: CaffeineDuration) {
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard let interval = duration.timeInterval else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.stop(reason: .expired)
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }
}
