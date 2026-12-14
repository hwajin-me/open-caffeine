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
    private static let brightTolerance: Float = 0.05
    /// Another app syncing brightness between displays (BetterDisplay) may fade one back
    /// up after it was set to 0; by then that has happened.
    static let darkCheck: TimeInterval = 0.5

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
    private let leftovers: BrightnessRestorer
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")

    /// The displays still to be given their brightness back, with their levels.
    private var entries: [DimmedDisplay] = []
    /// The displays `darken()` has dealt with. Each is set once and then left alone,
    /// whatever happens to its level, so this never fights over it with another app.
    private var handled: Set<String> = []
    /// To be set to 0 once the agent has confirmed.
    private var targets: Set<String> = []
    private var wantsDark = false
    /// Numbers the claims, so an answer to an earlier one is recognised.
    private var generation = 0
    private var losses = 0
    /// The agent is told only once the app is done restoring, so the two don't set the
    /// same level over each other (which restarts another app's fade).
    private var releasePending = false
    /// Darkened displays still to be checked once more.
    private var toKeepDark: Set<String> = []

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
        retry = Rescheduler(schedule)
        renewal = Rescheduler(schedule)
        answer = Rescheduler(schedule)
        darkCheck = Rescheduler(schedule)
        leftovers = BrightnessRestorer(journal: journal, control: control, schedule: schedule)
        guardian.onLost = { [weak self] in self?.leaseLost() }
    }

    /// Darkens the displays that are on. Call again when displays come or go: only new
    /// ones (or ones that were away) are touched.
    func darken() {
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
        handled = Set(online.map(\.id))
        let dimmable = new.filter(prepare)
        guard !dimmable.isEmpty else {
            releaseIfPending()
            return false
        }
        releasePending = false
        targets.formUnion(dimmable.map(\.id))
        claim()
        return true
    }

    /// Gives every darkened display its brightness back now, and checks on them later.
    func restore() {
        wantsDark = false
        generation += 1
        losses = 0
        handled = []
        targets = []
        renewal.cancel()
        answer.cancel()
        darkCheck.cancel()
        toKeepDark = []
        releasePending = true
        restore(attempt: 0)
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

    /// At launch and when displays change: an earlier run may have left displays dark, or
    /// one was away when the others got their brightness back. With an agent that is its
    /// job, also because it knows whether another copy of the app has them dark on purpose.
    func restoreLeftovers() {
        guard !wantsDark else { return }
        restore(attempt: 0)
        guard journal.load() != nil else { return }
        // Recovering now would end the lease early; the agent gets the release soon anyway.
        if guardian.isEnabled { if !releasePending { guardian.recover() } } else { leftovers.start() }
    }

    /// No time to check the result: the agent notices the app is gone and does that.
    func appWillTerminate() {
        retry.cancel()
        renewal.cancel()
        darkCheck.cancel()
        _ = BrightnessRestoration.pass(entries, on: control, attempt: 0)
    }

    /// Remembers the display's level. `false` if there is nothing to darken.
    private func prepare(_ display: ControllableDisplay) -> Bool {
        guard let level = control.brightness(of: display) else { return false }
        if let index = entries.firstIndex(where: { $0.id == display.id }) {
            // Still dark from last time: that isn't its real level, the entry has it.
            if BrightnessRestoration.isTooDark(level, original: entries[index].level) { return true }
            entries.remove(at: index)
        }
        guard level > BrightnessRestoration.dark else { return false }
        entries.append(DimmedDisplay(id: display.id, hardware: display.hardware, level: level))
        return true
    }

    private func claim() {
        generation += 1
        let generation = generation
        renewal.cancel()
        answer.after(Self.answerTime) { [weak self] in self?.claimAnswered(.unreachable, generation: generation) }
        guardian.arm(owner: owner, generation: generation, displays: entries) { [weak self] claim in
            self?.claimAnswered(claim, generation: generation)
        }
    }

    private func claimAnswered(_ claim: BrightnessClaim, generation: Int) {
        guard wantsDark, generation == self.generation else { return }
        answer.cancel()
        guard claim == .held else {
            log.error("The brightness guard doesn't answer for the displays, so leaving their brightness alone")
            restore()
            releaseIfPending()  // this claim set nothing, so there is no fade to protect
            if claim == .unreachable { onUnreachable() }
            return
        }
        for display in control.displays() where targets.contains(display.id) { control.setBrightness(0, of: display) }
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
            control.setBrightness(0, of: display)
        }
    }

    private func renewLater(unanswered: Int) {
        renewal.after(Self.renewInterval) { [weak self] in self?.renew(unanswered: unanswered) }
    }

    private func renew(unanswered: Int) {
        guard TimeInterval(unanswered) * Self.renewInterval < Self.answerTime else { return leaseLost() }
        let generation = generation
        renewLater(unanswered: unanswered + 1)
        guardian.renew(owner: owner, generation: generation) { [weak self] isHeld in
            guard let self, wantsDark, generation == self.generation else { return }
            if isHeld {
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
        guard losses <= Self.maxLosses, darkenNewDisplays() else { return restore() }
    }

    private func restore(attempt: Int) {
        guard !entries.isEmpty else { return releaseIfPending() }
        entries = BrightnessRestoration.pass(entries, on: control, attempt: attempt)
        guard !entries.isEmpty else { return releaseIfPending() }
        // The first passes are over well within the unrenewed lease. A display that takes
        // longer is the agent's as well, as it was before.
        if attempt >= 2 { releaseIfPending() }
        if attempt < BrightnessRestoration.delays.count {
            retry.after(BrightnessRestoration.delays[attempt]) { [weak self] in self?.restore(attempt: attempt + 1) }
        } else {
            log.error("\(self.entries.count) display(s) not restored; trying again when displays change or at launch")
        }
    }

    /// Until then the lease runs on unrenewed: if the app dies meanwhile, the agent restores.
    private func releaseIfPending() {
        guard releasePending else { return }
        releasePending = false
        guardian.release(owner: owner)
    }
}
