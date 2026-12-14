import Foundation

/// Re-checks for something macOS doesn't announce: the user allowing the helper in
/// System Settings. Often at first, then less, then not at all; whoever shows the
/// result (the app coming forward, the panel opening) calls `resume()`.
final class ApprovalPoller {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    private let isWaiting: () -> Bool
    private let recheck: () -> Void
    private let schedule: Scheduler
    private var elapsed: TimeInterval = 0
    /// Bumped to cancel the check that is already scheduled.
    private var generation = 0

    init(isWaiting: @escaping () -> Bool, recheck: @escaping () -> Void, schedule: @escaping Scheduler) {
        self.isWaiting = isWaiting
        self.recheck = recheck
        self.schedule = schedule
    }

    /// Every 3 s for the first minute, every 15 s up to ten minutes, then `nil`: stop.
    static func delay(afterWaiting elapsed: TimeInterval) -> TimeInterval? {
        if elapsed < 60 { return 3 }
        return elapsed < 600 ? 15 : nil
    }

    /// Starts over from the short delays, or stops if there is nothing to wait for.
    func restart() {
        generation += 1
        elapsed = 0
        scheduleNext()
    }

    /// Checks right away, then starts over if still waiting.
    func resume() {
        guard isWaiting() else { return }
        recheck()
        restart()
    }

    private func scheduleNext() {
        guard isWaiting(), let delay = Self.delay(afterWaiting: elapsed) else { return }
        let generation = generation
        schedule(delay) { [weak self] in
            guard let self, generation == self.generation else { return }
            elapsed += delay
            recheck()
            scheduleNext()
        }
    }
}
