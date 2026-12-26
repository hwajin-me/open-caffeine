import Foundation
import os.log

/// The agent's rules. Call everything on one queue.
///
/// While displays are dark, the app holds a *lease* it renews every 2 s. The agent gives
/// the brightness back as soon as the connection closes (the app quit, crashed or was
/// killed) or the lease runs out (it hangs or was stopped). The agent is the only one who
/// writes the journal, so two copies of the app can't overwrite each other's: the second
/// is turned down and only uses its black windows.
///
/// launchd starts the agent at login, when the app connects, and again when it died (any
/// exit status but 0, or a signal). With an entry in the journal it then first waits a
/// moment for an app that is still there, so that killing only the agent doesn't light up
/// the displays. It leaves when there is nothing to do, so nothing runs permanently.
///
/// What this can't cover: after a power cut the displays stay dark until login (the
/// brightness keys work); a monitor that is off or unplugged gets its level when it is
/// back while this or the app runs; and a *hung* app's black windows stay until it
/// recovers or is force-quit, though the brightness behind them returns.
final class BrightnessAgentCore {
    /// Five missed renewals.
    static let leaseTime: TimeInterval = 10
    /// For the app to renew its claim after the agent was restarted.
    static let startGrace: TimeInterval = 2

    /// No lease, no client, and nothing (more) to restore.
    var onIdle: () -> Void = {}

    private struct Lease {
        let connection: Int
        let owner: String
        let generation: Int
        var renewedAt: TimeInterval
    }

    private let journal: BrightnessJournalStoring
    private let control: BrightnessControlling
    private let clock: () -> TimeInterval
    private let restorer: BrightnessRestorer
    private let starting: Rescheduler
    private let expiry: Rescheduler
    private let ending: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine.guard", category: "dimming")
    private var lease: Lease?
    private var connections: Set<Int> = []
    private var isStarting = false
    private var isTerminating = false

    /// - Parameter clock: Must stand still while the Mac sleeps, as `schedule` does, so the
    ///   lease can't run out before the app had a chance to renew it.
    init(
        journal: BrightnessJournalStoring,
        control: BrightnessControlling,
        clock: @escaping () -> TimeInterval,
        schedule: @escaping Rescheduler.Scheduler
    ) {
        self.journal = journal
        self.control = control
        self.clock = clock
        starting = Rescheduler(schedule)
        expiry = Rescheduler(schedule)
        ending = Rescheduler(schedule)
        restorer = BrightnessRestorer(journal: journal, control: control, clock: clock, schedule: schedule)
        restorer.onFinish = { [weak self] in self?.idleCheck() }
    }

    func start() {
        isStarting = true
        starting.after(Self.startGrace) { [weak self] in
            guard let self else { return }
            isStarting = false
            restore()
        }
    }

    func connected(_ connection: Int) {
        connections.insert(connection)
    }

    func disconnected(_ connection: Int) {
        connections.remove(connection)
        if lease?.connection == connection {
            log.notice("The app is gone; restoring the brightness")
            endLease()
        } else {
            idleCheck()
        }
    }

    func arm(owner: String, generation: Int, displays: [DimmedDisplay], by connection: Int) -> Bool {
        guard !isTerminating, lease == nil || lease?.connection == connection else { return false }
        // Read once: what is merged is what was checked.
        var old = journal.load()
        if old == nil, restorer.rebuildIfCorrupt() { old = journal.load() }
        guard old != nil || !journal.exists else {
            log.error("The journal can't be read; no dimming, so that nothing in it is lost")
            return false
        }
        do {
            try journal.save(BrightnessJournal(
                owner: owner, generation: generation, displays: merged(displays, into: old?.displays ?? [])
            ))
        } catch {
            log.error("No journal, so no dimming: \(String(describing: error), privacy: .public)")
            if lease == nil { restore() }
            return false
        }
        starting.cancel()
        isStarting = false
        restorer.cancel()
        lease = Lease(connection: connection, owner: owner, generation: generation, renewedAt: clock())
        watchLease()
        return true
    }

    func renew(owner: String, generation: Int, by connection: Int) -> Bool {
        guard let lease, lease.connection == connection, lease.owner == owner, lease.generation == generation else {
            return false
        }
        self.lease?.renewedAt = clock()
        return true
    }

    func release(owner: String, by connection: Int) {
        guard lease?.connection == connection, lease?.owner == owner else { return }
        endLease()
    }

    /// A display may be back whose entry is still waiting.
    func displaysDidChange() {
        guard !isTerminating else { return }
        restorer.displaysDidChange()
        if lease == nil, !isStarting { restore() }
    }

    /// launchd is stopping the agent: logout, or the app was updated, removed, or disabled
    /// in Login Items. Restores, reads back once, and reports whether all is well.
    ///
    /// With a lease, or while just started again, the app may still be about to darken on
    /// the strength of a claim. So
    /// the levels are put back but the journal is kept, and whoever starts next (launchd's
    /// new agent, the agent at login, or the app) looks again; launchd is told to.
    func terminate(completion: @escaping (Bool) -> Void) {
        isTerminating = true
        // Just started again, the app may also hold an answer from the agent before.
        let mayBeDarkened = lease != nil || isStarting
        lease = nil
        expiry.cancel()
        starting.cancel()
        restorer.cancel()
        if mayBeDarkened {
            // The first passes never drop an entry, so the journal stays as it is.
            _ = BrightnessRestoration.pass(journal.load()?.displays ?? [], on: control, attempt: 0)
            return completion(false)
        }
        if restorer.isRestored(attempt: 0) { return completion(true) }
        ending.after(0.3) { [restorer] in completion(restorer.isRestored(attempt: 2)) }
    }

    /// Never loses an original: an entry whose display is still dark keeps its level, and
    /// one whose display is away stays on the list.
    private func merged(_ displays: [DimmedDisplay], into old: [DimmedDisplay]) -> [DimmedDisplay] {
        let online = control.displays()
        return displays.map { display in
            guard let entry = old.first(where: { $0.id == display.id }),
                  let level = online.first(where: { $0.id == display.id }).flatMap(control.brightness),
                  BrightnessRestoration.isTooDark(level, original: entry.level) else { return display }
            return entry
        } + old.filter { entry in !displays.contains { $0.id == entry.id } }
    }

    private func watchLease() {
        guard let lease else { return }
        let left = lease.renewedAt + Self.leaseTime - clock()
        guard left > 0 else {
            log.notice("The app doesn't answer; restoring the brightness")
            return endLease()
        }
        expiry.after(left) { [weak self] in self?.watchLease() }
    }

    private func endLease() {
        lease = nil
        expiry.cancel()
        restore()
    }

    private func restore() {
        restorer.start()
    }

    private func idleCheck() {
        guard lease == nil, !isStarting, !isTerminating, !restorer.isActive, connections.isEmpty else { return }
        onIdle()
    }
}
