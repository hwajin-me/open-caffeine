import Foundation
import os.log

/// Works through the journal until every display in it was seen bright again: restores
/// right away, then reads back and retries for about a minute.
///
/// What is left then belongs to displays that are off or disconnected. Their entries stay
/// on disk and this stops, rather than waiting for a monitor that may never return; it is
/// started again when displays change, at login and when the app opens.
final class BrightnessRestorer {
    var onFinish: (() -> Void)?

    // A second monitor can reset the first one after it already read back bright.
    // Keep both levels through the connection burst without delaying the first write.
    private let clock: () -> TimeInterval
    private var keepUntil: TimeInterval = -.infinity
    var isReconnecting: Bool { clock() < keepUntil }

    func displaysDidChange() {
        keepUntil = clock() + 3
    }

    private let journal: BrightnessJournalStoring
    private let control: BrightnessControlling
    private let next: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")
    private(set) var isActive = false

    init(
        journal: BrightnessJournalStoring,
        control: BrightnessControlling,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        schedule: @escaping Rescheduler.Scheduler
    ) {
        self.clock = clock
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
        guard var current = journal.load() ?? (rebuildIfCorrupt() ? journal.load() : nil) else { return true }
        let left = BrightnessRestoration.pass(current.displays, on: control, attempt: attempt,
                                              keepConfirmed: isActive && isReconnecting)
        // A valid, empty journal left by an interrupted cleanup must not block removal.
        if left.isEmpty || left != current.displays {
            current.displays = left
            // Failing here does no harm: an entry whose display is bright is ignored.
            try? journal.save(current)
        }
        return left.isEmpty
    }

    /// A corrupt journal would leave the displays it holds dark, and turn down every dimming
    /// after (nothing may be written over it). So it is set aside and written anew: the
    /// entries of its backup, the levels before the last dimming, and any display that is
    /// dark now with the fallback level. The passes then light what is dark and drop the
    /// rest, and a monitor that is away gets its level when it is back.
    ///
    /// - Returns: whether there is a readable journal (or none) now.
    @discardableResult
    func rebuildIfCorrupt() -> Bool {
        guard journal.isCorrupt else { return false }
        log.error("The journal is corrupt; setting it aside and lighting the displays")
        var entries = journal.loadBackup()?.displays ?? []
        let online = control.displays()
        let onlineIDs = Set(online.map(\.id))
        // An entry speaks for a display under a new UUID only if its own display is away:
        // the twin of one that is here needs a level of its own.
        for display in online
        where (control.brightness(of: display) ?? 0) <= BrightnessRestoration.dark
            && !entries.contains(where: {
                $0.id == display.id || ($0.hardware == display.hardware && !onlineIDs.contains($0.id))
            }) {
            let level = BrightnessRestoration.fallback
            entries.append(DimmedDisplay(id: display.id, hardware: display.hardware, level: level))
        }
        do {
            try journal.setAside()
        } catch {
            log.error("The corrupt journal can't be moved: \(String(describing: error), privacy: .public)")
            _ = BrightnessRestoration.pass(entries, on: control, attempt: 0)
            return false
        }
        do {
            try journal.save(BrightnessJournal(owner: "recovered", displays: entries))
        } catch {
            // No journal to work through: light them once, here and now.
            _ = BrightnessRestoration.pass(entries, on: control, attempt: 0)
        }
        return true
    }
}
