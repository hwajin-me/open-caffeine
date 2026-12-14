import Foundation

/// Runs the last piece of work once things have been quiet for a moment.
final class Debouncer {
    typealias Schedule = (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void

    private let schedule: Schedule
    private var latest = 0

    /// - Parameter schedule: Runs work once after a delay, on the main thread.
    init(schedule: @escaping Schedule) {
        self.schedule = schedule
    }

    func run(after delay: TimeInterval, _ work: @escaping () -> Void) {
        latest += 1
        let turn = latest
        schedule(delay) { [weak self] in
            guard let self, turn == self.latest else { return }
            work()
        }
    }

    func cancel() {
        latest += 1
    }
}
