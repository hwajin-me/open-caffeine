import Foundation
import os.log

/// What came of asking the agent to answer for darkened displays.
enum BrightnessClaim {
    case held
    /// Another copy of the app has them, or the journal can't be written.
    case refused
    case unreachable
}

/// Seam over the launchd agent that answers for darkened displays. The live implementation
/// is `BrightnessAgentClient`. Replies come on the main queue.
protocol BrightnessGuarding: AnyObject {
    /// macOS would run the agent.
    var isEnabled: Bool { get }
    /// The agent is gone, or forgot about this app.
    var onLost: () -> Void { get set }
    func arm(owner: String, generation: Int, displays: [DimmedDisplay], reply: @escaping (BrightnessClaim) -> Void)
    func renew(owner: String, generation: Int, reply: @escaping (Bool) -> Void)
    /// Everything is bright again as far as the app can tell; the agent makes sure.
    func release(owner: String)
    /// Has the agent look at the journal.
    func recover()
}

/// Turns the hardware brightness of the displays down to nothing, and back.
///
/// The brightness stays as set when a process ends. So no display is touched before the
/// agent has written its level down and said it answers for it (see `BrightnessAgentCore`);
/// without that only the black windows are left, which vanish with the app. While dark the
/// lease is renewed *from the main thread*, so a hung app loses it. When the app finds it
/// has lost the lease, it claims the displays again or, failing that, lights them.
final class BrightnessDimmer {
    static let renewInterval: TimeInterval = 2
    /// How long an answer may take; launchd may need a second to restart the agent.
    static let answerTime: TimeInterval = 4
    private static let maxLosses = 5
    /// The agent starts for the claim, and its very first start after an install or an
    /// update checks its signature at length: an unanswered claim is made again this soon.
    static let claimRetry: TimeInterval = 2
    private static let brightTolerance: Float = 0.05
    /// Another app syncing brightness between displays (BetterDisplay) may fade one back
    /// up after it was set to 0; by then that has happened.
    static let darkCheck: TimeInterval = 0.5
    /// A display is set to 0 only this soon after the agent said it answers for it: an app
    /// that stalled may have lost the lease, and the journal with it, by the time it goes
    /// on. Shorter than any way the journal can be emptied meanwhile, even by an agent that
    /// was killed and started again at once (see `BrightnessAgentFailureTests`).
    static let freshFor: TimeInterval = 1.5
    /// Reading a display that just came back may fail for a moment.
    static let rereadInterval: TimeInterval = 1
    private static let maxRereads = 5

    /// The agent should be there but didn't answer.
    var onUnreachable: () -> Void = {}

    private let control: BrightnessControlling
    private let journal: BrightnessJournalStoring
    private let guardian: BrightnessGuarding
    private let owner: String
    private let retry: Rescheduler
    private let renewal: Rescheduler
    private let answer: Rescheduler
    private let darkCheck: Rescheduler
    private let reread: Rescheduler
    private let reclaim: Rescheduler
    private let clock: () -> TimeInterval
    private let leftovers: BrightnessRestorer
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")

    /// The displays still to be given their brightness back, with their levels.
    private var entries: [DimmedDisplay] = []
    /// The displays `darken()` has dealt with. Each is set once and then left alone,
    /// whatever happens to its level, so this never fights over it with another app.
    private var handled: Set<String> = []
    /// Displays whose level was written down since the last `restore()`. Their entry is the
    /// last brightness the user had, and stays as it is until they are lit again: a reading
    /// taken later in the same dimming (after a lost lease, or with another app fading the
    /// display towards black) is no level the user chose.
    private var recorded: Set<String> = []
    /// To be set to 0 once the agent has confirmed.
    private var targets: Set<String> = []
    private var wantsDark = false
    /// Numbers the claims, so an answer to an earlier one is recognised.
    private var generation = 0
    private var losses = 0
    /// The agent is told only once the app is done restoring, so the two don't set the
    /// same level over each other (which restarts another app's fade).
    private var releasePending = false
    /// A display was set to 0 under the lease that hasn't been released yet.
    private var hasDarkened = false
    /// Darkened displays still to be checked once more.
    private var toKeepDark: Set<String> = []
    /// When the request was sent that the agent last confirmed; it renewed the lease
    /// after that.
    private var confirmedAt: TimeInterval = -.infinity
    private var rereads = 0

    init(
        control: BrightnessControlling,
        journal: BrightnessJournalStoring,
        guardian: BrightnessGuarding,
        owner: String = UUID().uuidString,
        clock: @escaping () -> TimeInterval,
        schedule: @escaping Rescheduler.Scheduler
    ) {
        self.clock = clock
        self.control = control
        self.journal = journal
        self.guardian = guardian
        self.owner = owner
        retry = Rescheduler(schedule)
        renewal = Rescheduler(schedule)
        answer = Rescheduler(schedule)
        darkCheck = Rescheduler(schedule)
        reread = Rescheduler(schedule)
        reclaim = Rescheduler(schedule)
        leftovers = BrightnessRestorer(journal: journal, control: control, clock: clock, schedule: schedule)
        guardian.onLost = { [weak self] in self?.connectionLost() }
    }

    /// Darkens the displays that are on. Call again when displays come or go: only new
    /// ones (or ones that were away) are touched.
    func darken() {
        rereads = 0  // displays changed: a new round for one that can't be read yet
        darkenNewDisplays()
    }

    /// - Returns: whether there was something to darken.
    @discardableResult
    private func darkenNewDisplays() -> Bool {
        guard guardian.isEnabled else { return false }
        wantsDark = true
        retry.cancel()
        leftovers.cancel()
        let online = control.displays()
        let new = online.filter { !handled.contains($0.id) }
        let levels = new.map { control.brightness(of: $0) }
        // One that can't be read yet is looked at again, instead of being left lit.
        let unreadable = Set(zip(new, levels).filter { $0.1 == nil }.map(\.0.id))
        let onlineIDs = Set(online.map(\.id))
        handled = onlineIDs.subtracting(unreadable)
        if unreadable.isEmpty { rereads = 0 }
        if !unreadable.isEmpty, rereads < Self.maxRereads {
            rereads += 1
            reread.after(Self.rereadInterval) { [weak self] in
                guard let self, wantsDark else { return }
                darkenNewDisplays()
            }
        }
        let dimmable = zip(new, levels).compactMap { display, level in
            level.flatMap { prepare(display, level: $0, online: onlineIDs) ? display : nil }
        }
        guard !dimmable.isEmpty else {
            releaseIfPending()
            return false
        }
        releasePending = false
        targets.formUnion(dimmable.map(\.id))
        claim()
        return true
    }

    /// Displays that are gone now count as new when they come back, even if that is before
    /// the next `darken()`: a monitor replugged within a moment may come back bright.
    func forgetAbsentDisplays() {
        handled.formIntersection(control.displays().map(\.id))
    }

    /// Gives every darkened display its brightness back now, and checks on them later.
    func restore() {
        wantsDark = false
        generation += 1
        losses = 0
        handled = []
        recorded = []
        targets = []
        renewal.cancel()
        answer.cancel()
        darkCheck.cancel()
        reread.cancel()
        reclaim.cancel()
        rereads = 0
        toKeepDark = []
        confirmedAt = -.infinity
        releasePending = true
        restore(attempt: 0, holdBright: true)
    }

    /// Every darkened display that is on shows its level again, near enough. Another app
    /// (BetterDisplay's brightness sync, say) may hold one down and fade it in.
    var isBright: Bool {
        let online = control.displays()
        return entries.allSatisfy { entry in
            guard let display = online.first(where: { $0.id == entry.id }),
                  let level = control.brightness(of: display) else { return true }
            return level >= entry.level - Self.brightTolerance
        }
    }

    func displaysDidChange() {
        leftovers.displaysDidChange()
    }

    /// At launch and when displays change: an earlier run may have left displays dark, or
    /// one was away when the others got their brightness back. With an agent that is its
    /// job, also because it knows whether another copy of the app has them dark on purpose.
    func restoreLeftovers() {
        guard !wantsDark else { return }
        // Displays that came back while the restore right after a dimming still runs keep
        // its hold on a jump to full.
        restore(attempt: 0, holdBright: releasePending)
        // A corrupt journal too: whoever restores sets it aside and lights the displays.
        guard journal.load() != nil || journal.exists else { return }
        // Recovering now would end the lease early; the agent gets the release soon anyway.
        if guardian.isEnabled { if !releasePending { guardian.recover() } } else { leftovers.start() }
    }

    /// No time to check the result: the agent notices the app is gone and does that.
    func appWillTerminate() {
        retry.cancel()
        renewal.cancel()
        darkCheck.cancel()
        reread.cancel()
        reclaim.cancel()
        _ = BrightnessRestoration.pass(entries, on: control, attempt: 0)
    }

    private func claim() {
        generation += 1
        let generation = generation
        let sentAt = clock()
        renewal.cancel()
        answer.after(Self.answerTime) { [weak self] in self?.claimAnswered(.unreachable, generation: generation) }
        guardian.arm(owner: owner, generation: generation, displays: entries) { [weak self] claim in
            self?.claimAnswered(claim, generation: generation, sentAt: sentAt)
        }
    }

    private func claimAnswered(_ claim: BrightnessClaim, generation: Int, sentAt: TimeInterval = -.infinity) {
        guard wantsDark, generation == self.generation else { return }
        answer.cancel()
        if claim == .held, !isFresh(sentAt) {
            log.error("The guard's answer came too late to trust; claiming the displays again")
            return leaseLost()
        }
        if claim == .held { confirmedAt = sentAt }
        guard claim == .held else {
            if claim == .unreachable, !hasDarkened, losses < Self.maxLosses {
                // Nothing is dark yet, and the cover keeps the screens black meanwhile.
                losses += 1
                self.generation += 1  // a late answer to this claim is out of date
                log.notice("The brightness guard didn't answer; asking again")
                handled.subtract(targets)
                targets = []
                onUnreachable()
                return reclaim.after(Self.claimRetry) { [weak self] in
                    guard let self, wantsDark else { return }
                    darkenNewDisplays()
                }
            }
            log.error("The brightness guard doesn't answer for the displays, so leaving their brightness alone")
            let darkenedBefore = hasDarkened
            restore()
            // This claim set nothing; displays an earlier one darkened keep the lease while
            // their levels come back.
            if !darkenedBefore { releaseIfPending() }
            if claim == .unreachable { onUnreachable() }
            return
        }
        for display in control.displays() where targets.contains(display.id) {
            // Reading the displays may have taken a while: still within the lease?
            guard isFresh(sentAt) else { return leaseLost() }
            control.setBrightness(0, of: display)
            hasDarkened = true
        }
        log.notice("Darkened \(self.targets.count) display(s)")
        toKeepDark.formUnion(targets)
        targets = []
        renewLater(unanswered: 0)
        darkCheck.after(Self.darkCheck) { [weak self] in self?.keepDark() }
    }

    /// Once, a moment after darkening: what another app brought back up goes to 0 again.
    /// Later changes are left alone, so this never fights over a level.
    private func keepDark() {
        let ids = toKeepDark
        toKeepDark = []
        for display in control.displays() where ids.contains(display.id) {
            guard let level = control.brightness(of: display), level > 0 else { continue }
            guard isFresh(confirmedAt) else { return }  // the lease may be gone: best effort, skip
            control.setBrightness(0, of: display)
            hasDarkened = true
        }
    }

    private func renewLater(unanswered: Int) {
        renewal.after(Self.renewInterval) { [weak self] in self?.renew(unanswered: unanswered) }
    }

    private func renew(unanswered: Int) {
        guard TimeInterval(unanswered) * Self.renewInterval < Self.answerTime else { return leaseLost() }
        let generation = generation
        let sentAt = clock()
        renewLater(unanswered: unanswered + 1)
        guardian.renew(owner: owner, generation: generation) { [weak self] isHeld in
            guard let self, wantsDark, generation == self.generation else { return }
            if isHeld {
                confirmedAt = max(confirmedAt, sentAt)
                losses = 0
                renewLater(unanswered: 0)
            } else {
                leaseLost()
            }
        }
    }

    /// The agent was killed, or it gave the displays their brightness back because this app
    /// was stuck. Either way nobody answers for them now.
    private func leaseLost() {
        guard wantsDark else { return }
        losses += 1
        handled = []
        targets = []
        // Nothing is set to 0 on the strength of the lease that was lost.
        darkCheck.cancel()
        toKeepDark = []
        confirmedAt = -.infinity
        guard losses <= Self.maxLosses, darkenNewDisplays() else { return restore() }
    }

    /// The agent confirmed a request sent then recently enough that its lease still runs.
    private func isFresh(_ sentAt: TimeInterval) -> Bool {
        clock() - sentAt < Self.freshFor
    }

    /// - Parameter holdBright: This is the restore right after the dimming, see `pass`.
    private func restore(attempt: Int, holdBright: Bool = false) {
        guard !entries.isEmpty else { return releaseIfPending() }
        entries = BrightnessRestoration.pass(entries, on: control, attempt: attempt, holdBright: holdBright,
                                             keepConfirmed: leftovers.isReconnecting)
        guard !entries.isEmpty else { return releaseIfPending() }
        // The first passes are over well within the unrenewed lease. A display that takes
        // longer is the agent's as well, as it was before.
        if attempt >= 2 { releaseIfPending() }
        if attempt < BrightnessRestoration.delays.count {
            retry.after(BrightnessRestoration.delays[attempt]) { [weak self] in
                self?.restore(attempt: attempt + 1, holdBright: holdBright)
            }
        } else {
            log.error("\(self.entries.count) display(s) not restored; trying again when displays change or at launch")
        }
    }

    /// Until then the lease runs on unrenewed: if the app dies meanwhile, the agent restores.
    private func releaseIfPending() {
        guard releasePending else { return }
        releasePending = false
        hasDarkened = false
        guardian.release(owner: owner)
    }
}

private extension BrightnessDimmer {
    /// Remembers the display's level. `false` if there is nothing to darken.
    ///
    /// A display that comes back under another UUID (another port) takes over the entry of
    /// the one with its vendor, model and serial number that is gone, with its level.
    func prepare(_ display: ControllableDisplay, level: Float, online: Set<String>) -> Bool {
        let index = entries.firstIndex { $0.id == display.id } ?? entries.firstIndex {
            $0.hardware == display.hardware && !online.contains($0.id)
        }
        if let index, entries[index].id != display.id {
            if recorded.remove(entries[index].id) != nil { recorded.insert(display.id) }
            entries[index].id = display.id
        }
        if let index {
            // Written down already in this dimming: that is the level to go back to.
            if recorded.contains(display.id) { return true }
            // Still dark from last time: that isn't its real level, the entry has it.
            if BrightnessRestoration.isTooDark(level, original: entries[index].level) {
                recorded.insert(display.id)
                return true
            }
            entries.remove(at: index)
        }
        guard level > BrightnessRestoration.dark else { return false }
        entries.append(DimmedDisplay(id: display.id, hardware: display.hardware, level: level))
        recorded.insert(display.id)
        log.notice("Recorded brightness \(level, format: .fixed(precision: 3)) to restore")
        return true
    }

    /// Before any lease was held and nothing is dark, a lost connection loses nothing: the
    /// claim on its way is answered as unreachable when its time is up, and asked again.
    /// Counting it as well would use up the tries twice as fast.
    func connectionLost() {
        guard hasDarkened || confirmedAt > -.infinity else { return }
        leaseLost()
    }
}
