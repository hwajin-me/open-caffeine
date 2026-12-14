import Foundation
import os.log

/// Seam over the process that restores the brightness if this one dies. The live
/// implementation is `BrightnessGuardProcess`.
protocol BrightnessGuarding: AnyObject {
    /// Makes sure the guard is running. Returns whether it is.
    func start(owner: String) -> Bool
    /// Tells it there is nothing left to restore.
    func dismiss()
}

/// Turns the hardware brightness of the displays down to nothing, and back.
///
/// The brightness stays as set when a process ends, so before touching a display its
/// level goes into a journal on disk and a guard process is started. If either fails
/// the display is left alone. An entry stays in the journal until its display was
/// seen bright again: the app retries, then the guard, then the app's next launch.
final class BrightnessDimmer {
    private let control: BrightnessControlling
    private let journal: BrightnessJournalStoring
    private let guardian: BrightnessGuarding
    private let owner: String
    private let retry: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")

    /// The displays still to be given their brightness back; mirrors the journal.
    private var entries: [DimmedDisplay] = []
    /// The displays `darken()` has dealt with. Each is set once and then left alone,
    /// whatever happens to its level, so this never fights over it with another app.
    private var handled: Set<String> = []

    init(
        control: BrightnessControlling,
        journal: BrightnessJournalStoring,
        guardian: BrightnessGuarding,
        owner: String = UUID().uuidString,
        schedule: @escaping Rescheduler.Scheduler
    ) {
        self.control = control
        self.journal = journal
        self.guardian = guardian
        self.owner = owner
        self.retry = Rescheduler(schedule)
    }

    /// Darkens the displays that are on. Call again when displays come or go: only new
    /// ones (or ones that were away) are touched.
    func darken() {
        retry.cancel()
        let online = control.displays()
        let new = online.filter { !handled.contains($0.id) }
        handled = Set(online.map(\.id))
        var entries = entries
        let targets = new.filter { display in
            guard let level = control.brightness(of: display) else { return false }
            if let index = entries.firstIndex(where: { $0.id == display.id }) {
                // Still dark from last time: that isn't its real level, the journal has it.
                if BrightnessRestoration.isTooDark(level, original: entries[index].level) { return true }
                entries.remove(at: index)
            }
            guard level > BrightnessRestoration.dark else { return false }
            entries.append(DimmedDisplay(id: display.id, hardware: display.hardware, level: level))
            return true
        }
        guard !targets.isEmpty, protect(entries) else { return }
        for display in targets { control.setBrightness(0, of: display) }
        log.notice("Darkened \(targets.count) display(s)")
    }

    /// Gives every darkened display its brightness back now, and checks on them later.
    func restore() {
        handled = []
        restore(attempt: 0)
    }

    /// At launch: a previous run may have died with the displays dark.
    func restoreLeftovers() {
        guard let leftovers = journal.load()?.displays, !leftovers.isEmpty else { return }
        log.notice("Restoring \(leftovers.count) display(s) from an earlier run")
        // If this fails the old journal is still there, and so are the entries.
        _ = protect(leftovers)
        entries = leftovers
        restore()
    }

    /// No time to check the result: the guard notices the app is gone and does that.
    func appWillTerminate() {
        retry.cancel()
        _ = BrightnessRestoration.pass(entries, on: control, attempt: 0)
    }

    private func restore(attempt: Int) {
        guard !entries.isEmpty else { return }
        let left = BrightnessRestoration.pass(entries, on: control, attempt: attempt)
        if left != entries {
            entries = left
            // Failing here does no harm: an entry whose display is bright is ignored.
            try? journal.save(BrightnessJournal(owner: owner, displays: left))
        }
        if left.isEmpty {
            guardian.dismiss()
        } else if attempt < BrightnessRestoration.delays.count {
            retry.after(BrightnessRestoration.delays[attempt]) { [weak self] in self?.restore(attempt: attempt + 1) }
        } else {
            log.error("\(left.count) display(s) not restored; trying again when displays change or at launch")
        }
    }

    /// Writes `entries` down and gets the guard running, before any display is touched.
    private func protect(_ entries: [DimmedDisplay]) -> Bool {
        guard guardian.start(owner: owner) else {
            log.error("No guard process, so leaving the brightness alone")
            return false
        }
        do {
            try journal.save(BrightnessJournal(owner: owner, displays: entries))
        } catch {
            log.error("No journal, so leaving the brightness alone: \(String(describing: error), privacy: .public)")
            if self.entries.isEmpty { guardian.dismiss() }
            return false
        }
        self.entries = entries
        return true
    }
}
