import Foundation

/// Works through the journal until every display in it was seen bright again: restores
/// right away, then reads back and retries for about a minute.
///
/// What is left then belongs to displays that are off or disconnected. Their entries stay
/// on disk and this stops, rather than waiting for a monitor that may never return; it is
/// started again when displays change, at login and when the app opens.
final class BrightnessRestorer {
    var onFinish: (() -> Void)?

    private let journal: BrightnessJournalStoring
    private let control: BrightnessControlling
    private let next: Rescheduler
    private(set) var isActive = false

    init(
        journal: BrightnessJournalStoring,
        control: BrightnessControlling,
        schedule: @escaping Rescheduler.Scheduler
    ) {
        self.journal = journal
        self.control = control
        next = Rescheduler(schedule)
    }

    func start() {
        isActive = true
        pass(attempt: 0)
    }

    func cancel() {
        next.cancel()
        isActive = false
    }

    private func pass(attempt: Int) {
        if !isRestored(attempt: attempt), attempt < BrightnessRestoration.delays.count {
            next.after(BrightnessRestoration.delays[attempt]) { [weak self] in self?.pass(attempt: attempt + 1) }
        } else {
            cancel()
            onFinish?()
        }
    }

    /// One pass over the journal; `true` once nothing is left in it.
    func isRestored(attempt: Int) -> Bool {
        guard var current = journal.load() else { return true }
        let left = BrightnessRestoration.pass(current.displays, on: control, attempt: attempt)
        if left != current.displays {
            current.displays = left
            // Failing here does no harm: an entry whose display is bright is ignored.
            try? journal.save(current)
        }
        return left.isEmpty
    }
}
