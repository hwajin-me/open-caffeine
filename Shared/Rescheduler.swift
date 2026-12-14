import Foundation

/// One piece of work that is waiting its turn. Scheduling again, or cancelling, drops
/// the one before.
final class Rescheduler {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    private let schedule: Scheduler
    private var generation = 0

    init(_ schedule: @escaping Scheduler) {
        self.schedule = schedule
    }

    func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        cancel()
        schedule(delay) { [weak self, generation] in
            if self?.generation == generation { work() }
        }
    }

    func cancel() {
        generation += 1
    }
}
