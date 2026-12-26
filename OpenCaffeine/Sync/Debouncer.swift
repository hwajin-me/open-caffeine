import Foundation

/// Runs the last piece of work once things have been quiet for a moment.
final class Debouncer {
    typealias Schedule = Rescheduler.Scheduler
    private let pending: Rescheduler

    init(schedule: @escaping Schedule) {
        pending = Rescheduler(schedule)
    }

    func run(after delay: TimeInterval, _ work: @escaping () -> Void) {
        pending.after(delay, work)
    }

    func cancel() {
        pending.cancel()
    }
}
