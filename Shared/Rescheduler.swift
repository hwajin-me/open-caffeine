import Foundation

/// One piece of work that is waiting its turn. Scheduling again, or cancelling, drops
/// the one before.
final class Rescheduler {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    private let schedule: Scheduler
    private var generation = 0
    /// The scheduler may keep its timer for a long time. Release cancelled captures now.
    private var pending: (() -> Void)?

    init(_ schedule: @escaping Scheduler) {
        self.schedule = schedule
    }

    func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        cancel()
        pending = work
        schedule(delay) { [weak self, generation] in
            guard let self, self.generation == generation else { return }
            let work = pending
            pending = nil
            work?()
        }
    }

    func cancel() {
        generation += 1
        pending = nil
    }
}
