import Combine
import Foundation
import os.log

/// Seam over the privileged helper that flips `pmset disablesleep`. The live
/// implementation is `LidSleepHelperClient`.
protocol SleepDisabling: AnyObject {
    /// `completion` runs on the main queue with whether macOS now matches the request.
    func setSleepDisabled(_ disabled: Bool, completion: @escaping (Bool) -> Void)
}

/// Seam over "put the Mac to sleep now". The live implementation lives in `SystemAdapters`.
protocol SystemSleeping {
    func sleepNow() throws
}

/// Applies "Stay awake with lid closed": asks the helper to block lid-close sleep
/// while `LidSleepPolicy` allows it, puts sleep back the moment it doesn't, and
/// turns the built-in display off when the lid closes.
///
/// macOS's setting is tracked as *desired* (from the policy), *confirmed* (by the
/// helper), and *in flight*. One request at a time, so replies can't cross; a
/// refused one is retried with backoff; a changed answer goes out right away.
/// What happens to a shut lid when sleep comes back is the helper's job — except
/// when the helper itself goes away while the app keeps running.
final class LidSleepController: ObservableObject {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    @Published private(set) var state: LidSleepState = .off

    private let conditions: () -> LidSleepConditions
    /// Whether macOS would start the helper at all. Unlike the one in the conditions,
    /// this also counts with the switch off: a release still has to reach the helper.
    private let helperIsApproved: () -> Bool
    private let helper: SleepDisabling
    private let display: DisplaySleeping
    private let system: SystemSleeping
    /// Lid shut and macOS would sleep for it (not closed-display mode).
    private let closedLidShouldSleep: () -> Bool
    /// The kernel's `SleepDisabled` flag: decides whether sleep is really still off.
    private let sleepDisabledNow: () -> Bool?
    private let schedule: Scheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "lid")

    private var wanted: LidSleepState = .off
    /// The `disablesleep` value the policy wants.
    private var desired = false
    /// What the helper last confirmed; `nil` once it restarted and nobody knows.
    private var confirmed: Bool? = false
    /// The request on the wire, if any.
    private var inFlight: Bool?
    /// This app asked for a hold and no release of it has been confirmed since.
    private var mayHold = false
    /// Consecutive refused requests: drive the backoff and the warnings.
    private var failures = 0
    private var retryPending = false
    /// Bumped to cancel a waiting retry.
    private var retryGeneration = 0
    private var appTerminating = false
    /// How long a lost helper may take to put sleep back, or a new one to hold it
    /// again, before a shut lid sleeps the Mac.
    private static let lidGrace: TimeInterval = 5
    /// How many times to look: a helper being stopped may take 30 s to put sleep back.
    private static let maxLidChecks = 12
    private var lidCheckPending = false

    init(
        conditions: @escaping () -> LidSleepConditions,
        helperIsApproved: @escaping () -> Bool,
        helper: SleepDisabling,
        display: DisplaySleeping,
        system: SystemSleeping,
        closedLidShouldSleep: @escaping () -> Bool,
        sleepDisabledNow: @escaping () -> Bool?,
        schedule: @escaping Scheduler = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.conditions = conditions
        self.helperIsApproved = helperIsApproved
        self.helper = helper
        self.display = display
        self.system = system
        self.closedLidShouldSleep = closedLidShouldSleep
        self.sleepDisabledNow = sleepDisabledNow
        self.schedule = schedule
    }

    /// Re-evaluates after any input changed: session, switch, power, heat, approval.
    func refresh() {
        wanted = LidSleepPolicy.state(for: conditions())
        let wantsDisabled = wanted == .active
        if wantsDisabled != desired {
            desired = wantsDisabled
            failures = 0
            cancelRetry()  // a changed answer goes out now, not after the backoff
        }
        reconcile()
        publish()
    }

    /// The helper crashed and launchd restarted it: what it holds is unknown now.
    func helperInterrupted() {
        confirmed = nil
        cancelRetry()
        reconcile()
        publish()
    }

    /// The helper can't be reached anymore (unregistered or refused). What this app
    /// holds is unknown now: a wanted hold is asked for again from a new connection.
    ///
    /// If the app keeps running (approval revoked, not quitting or a shutdown) and
    /// the lid is shut with sleep back, nothing may re-check the lid, so put the Mac
    /// to sleep as the closed lid would have — unless the hold is back in a moment,
    /// or this app wasn't keeping the Mac awake in the first place.
    func helperInvalidated() {
        let mayHaveHeld = mayHold
        confirmed = nil
        refresh()
        guard mayHaveHeld, !lidCheckPending else { return }
        scheduleLidCheck(checksLeft: Self.maxLidChecks)
    }

    private func scheduleLidCheck(checksLeft: Int) {
        lidCheckPending = true
        schedule(Self.lidGrace) { [weak self] in
            guard let self else { return }
            lidCheckPending = false
            guard !appTerminating, confirmed != true else { return }
            publish()  // with no helper to answer, this is what notices sleep is back
            if sleepDisabledNow() == false {
                sleepAShutLidWithoutHelper()
            } else if checksLeft > 1 {
                scheduleLidCheck(checksLeft: checksLeft - 1)
            }
        }
    }

    private func sleepAShutLidWithoutHelper() {
        // The hold is gone. Retries may keep losing the helper; sleep only once for it.
        mayHold = false
        guard closedLidShouldSleep() else { return }
        log.notice("Helper gone with the lid shut; sleeping now")
        do {
            try system.sleepNow()
        } catch {
            log.error("Sleep request failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The app is quitting (or the Mac shutting down): the helper connection is about
    /// to close for that reason, which is no cause to put the Mac to sleep.
    func appWillTerminate() {
        appTerminating = true
    }

    /// The lid just closed. With nothing else lit, make sure the built-in display
    /// is off rather than glowing under the lid. `displaysleepnow` blanks every
    /// display, so leave it alone when an external monitor is in use.
    func lidDidClose(externalDisplayCount: Int) {
        guard state == .active, externalDisplayCount == 0 else { return }
        do {
            try display.sleepDisplayNow()
        } catch {
            log.error("Lid closed, display sleep failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func reconcile() {
        // Without approval a request can only fail, over and over. `refresh()` sends it
        // once approval is back, and the helper undoes a leftover hold when it starts.
        guard inFlight == nil, !retryPending, confirmed != desired, helperIsApproved() else { return }
        let value = desired
        inFlight = value
        if value { mayHold = true }
        helper.setSleepDisabled(value) { [weak self] accepted in
            self?.finish(value, accepted: accepted)
        }
    }

    private func finish(_ value: Bool, accepted: Bool) {
        inFlight = nil
        if accepted {
            confirmed = value
            if !value { mayHold = false }
            failures = 0
        } else {
            // A refusal says nothing reliable about what this app still holds (the
            // helper may already have let go of a failed release): ask, don't assume.
            confirmed = nil
            if value == desired {
                failures += 1
                log.error("Helper refused disablesleep=\(value, privacy: .public) (\(self.failures)x); retrying")
                scheduleRetry()
            }
        }
        reconcile()
        publish()
    }

    private func scheduleRetry() {
        retryPending = true
        let generation = retryGeneration
        schedule(min(60, pow(2, Double(failures)))) { [weak self] in
            guard let self, generation == retryGeneration else { return }
            retryPending = false
            reconcile()
            publish()
        }
    }

    private func cancelRetry() {
        retryGeneration += 1
        retryPending = false
    }

    private func publish() {
        let shown: LidSleepState
        if desired {
            shown = confirmed == true ? .active : (failures > 0 ? .unavailable : .off)
        } else if confirmed != false, failures > 0, sleepDisabledNow() != false {
            shown = .restoreFailed
        } else if confirmed == nil, sleepDisabledNow() == true, !helperIsApproved() {
            shown = .restoreFailed  // nobody left to ask, and sleep is still off
        } else {
            shown = wanted
        }
        if state != shown { state = shown }
    }
}
