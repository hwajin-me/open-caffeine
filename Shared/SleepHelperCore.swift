import Foundation

/// What the root helper can do to the system. The live version is
/// `PMSetSleepControl`; tests pass a fake, so the helper's rules are unit-tested.
protocol SleepControlling: AnyObject {
    var hasMarker: Bool { get }
    /// Durably records "sleep may be disabled" before it is. `false` if it couldn't.
    func writeMarker() -> Bool
    func removeMarker()
    /// Sets `disablesleep`; `true` only once the kernel reports the new value.
    func setSleepDisabled(_ disabled: Bool) -> Bool
    /// Puts the Mac to sleep if the lid is shut and macOS would sleep for that.
    func sleepIfLidIsClosed()
}

/// The root helper's rules. Call everything on one queue.
///
/// Sleep is one system-wide setting shared by every app connection: it is disabled
/// while anyone holds it and restored when the last holder lets go (asks, quits,
/// or crashes). The marker is written before disabling and removed only once sleep
/// is confirmed back, a failed restore is retried until it works, and a launch that
/// finds a marker undoes the earlier run. macOS decides about sleep when the lid
/// closes, so after an owned restore a shut lid gets the Mac to sleep — once
/// `lidGrace` has passed with nobody holding sleep again, so stopping a session and
/// starting another doesn't sleep the Mac in between.
final class SleepHelperCore {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    /// Runs when there is nothing left to do: no connections, holders, pending
    /// restore, or lid check.
    var onIdle: () -> Void = {}

    /// An app that held sleep is gone, its hold not released yet: perhaps its user is
    /// logging out, and something else wants to hold on without a gap.
    var onHolderLost: () -> Void = {}

    /// Asked before leaving: something else still needs this process.
    var staysResident: () -> Bool = { false }

    private let control: SleepControlling
    private let retryInterval: TimeInterval
    private let lidGrace: TimeInterval
    /// The same for an app that said it is being updated, so a session with the lid shut
    /// survives. Sleep itself is back meanwhile: if the new app never comes, or this
    /// process dies, all that is lost is this delay.
    private let relaunchGrace: TimeInterval
    private let schedule: Scheduler
    private var holders: Set<Int> = []
    private var openConnections = 0
    private var restorePending = false
    /// Set by an owned release (or recovery) until the lid has been checked: once
    /// sleep has been back for `lidGrace`, sleep a shut lid.
    private var sleepAfterRestore = false
    /// Bumped for every new lid check, so one left from an earlier release does nothing.
    private var lidCheckGeneration = 0
    private var retryScheduled = false
    private var terminating = false
    private(set) var appIsGone = false
    private var cleanupPending = false
    private var relaunching: Set<Int> = []
    /// An update replaced the app and this helper on disk: the new app can't verify this
    /// process anymore, so leave when there is nothing left to do, resident or not.
    private var wasReplaced = false
    private var nextGrace: TimeInterval = 0

    init(
        control: SleepControlling,
        retryInterval: TimeInterval,
        lidGrace: TimeInterval,
        relaunchGrace: TimeInterval = 60,
        schedule: @escaping Scheduler
    ) {
        self.control = control
        self.retryInterval = retryInterval
        self.lidGrace = lidGrace
        self.relaunchGrace = relaunchGrace
        self.schedule = schedule
    }

    /// At launch: a marker left behind means an earlier run died with sleep disabled.
    func recover() {
        guard control.hasMarker else { return }
        nextGrace = lidGrace
        restore(sleepingAShutLid: true)
    }

    func connectionOpened() {
        openConnections += 1
    }

    /// The app quit, crashed, was killed, or was rejected by the signing check.
    func connectionClosed(_ holder: Int) {
        openConnections -= 1
        let updating = relaunching.remove(holder) != nil
        if !updating, holders.contains(holder) { onHolderLost() }
        release(holder, grace: updating ? relaunchGrace : lidGrace)
        if updating { wasReplaced = true }
        idleCheck()
    }

    /// This holder's app will be gone for a moment because of an update.
    func expectRelaunch(of holder: Int) {
        relaunching.insert(holder)
    }

    /// The app and this helper were replaced on disk. A hold goes on, also the one while
    /// nobody is logged in; without one this process leaves.
    func wasReplacedOnDisk() {
        wasReplaced = true
        idleCheck()
    }

    /// The app was deleted: let go of everything, whoever still asks for it. launchd
    /// can't start this helper again, so it must not leave sleep disabled behind.
    func appWasDeleted(cleanup: @escaping () -> Bool = { true }) {
        guard !appIsGone else { return }
        appIsGone = true
        cleanupPending = true
        if !holders.isEmpty {
            holders.removeAll()
            nextGrace = lidGrace
            restore(sleepingAShutLid: true)
        }
        finishDeletion(cleanup, delay: retryInterval)
    }

    /// Sleep can be restored independently of Screen Sharing or a failed file removal.
    /// Only one retry is outstanding, with slower checks for a persistent disk error.
    private func finishDeletion(_ cleanup: @escaping () -> Bool, delay: TimeInterval) {
        if cleanup() {
            cleanupPending = false
            idleCheck()
        } else {
            schedule(delay) { [weak self] in
                guard let self, !terminating else { return }
                finishDeletion(cleanup, delay: min(delay * 2, 300))
            }
        }
    }

    /// - Returns: whether macOS now matches what this holder asked for.
    func request(_ disabled: Bool, by holder: Int) -> Bool {
        relaunching.remove(holder)  // still here, so the update didn't happen
        if disabled {
            guard !terminating, !appIsGone else { return false }
            guard !holders.contains(holder) else { return true }
            if holders.isEmpty {
                guard disable() else { return false }
            }
            holders.insert(holder)
            return true
        }
        guard holders.contains(holder) else { return holders.isEmpty ? !restorePending : true }
        return release(holder, grace: lidGrace)
    }

    func idleCheck() {
        guard !cleanupPending else { return }
        guard openConnections <= 0 || appIsGone, holders.isEmpty, !restorePending, !sleepAfterRestore else { return }
        guard appIsGone || wasReplaced || !staysResident() else { return }
        onIdle()
    }

    /// launchd is stopping the helper (unregistered, shutdown). Refuse new holds,
    /// put sleep back — retrying a few times — and report whether that worked, so
    /// the process can exit non-zero (launchd restarts it if still loaded) when not.
    ///
    /// It never puts the Mac to sleep here: it can't tell a revoked approval (macOS
    /// keeps running) from a shutdown. The app can, and sleeps a shut lid itself
    /// when the helper goes away holding sleep for it. So a lid check still waiting,
    /// or one a pending restore would start, is dropped: sleeping now could stall a
    /// shutdown, and with sleep back the Mac still idles to sleep.
    func terminate(attempts: Int, retryInterval: TimeInterval, completion: @escaping (Bool) -> Void) {
        terminating = true
        sleepAfterRestore = false
        let wasHeld = !holders.isEmpty
        holders.removeAll()
        guard wasHeld || restorePending || control.hasMarker else { return completion(true) }
        attemptTermination(1, of: attempts, every: retryInterval, completion: completion)
    }

    private func attemptTermination(
        _ attempt: Int,
        of attempts: Int,
        every interval: TimeInterval,
        completion: @escaping (Bool) -> Void
    ) {
        if control.setSleepDisabled(false) {
            restorePending = false
            control.removeMarker()
            return completion(true)
        }
        restorePending = true
        guard attempt < attempts else { return completion(false) }
        schedule(interval) { [weak self] in
            self?.attemptTermination(attempt + 1, of: attempts, every: interval, completion: completion)
        }
    }

    @discardableResult
    private func release(_ holder: Int, grace: TimeInterval) -> Bool {
        guard holders.remove(holder) != nil, holders.isEmpty else { return true }
        nextGrace = grace
        return restore(sleepingAShutLid: true)
    }

    private func disable() -> Bool {
        guard control.writeMarker() else { return false }
        guard control.setSleepDisabled(true) else {
            // pmset can fail late, so it may have applied anyway: get sleep back
            // (keeping the marker until that is confirmed). Nothing was held.
            restore(sleepingAShutLid: false)
            return false
        }
        restorePending = false
        sleepAfterRestore = false  // held again: a pending release no longer applies
        return true
    }

    @discardableResult
    private func restore(sleepingAShutLid: Bool) -> Bool {
        if sleepingAShutLid { sleepAfterRestore = true }
        guard control.setSleepDisabled(false) else {
            restorePending = true
            scheduleRetry()
            return false
        }
        restorePending = false
        control.removeMarker()
        if sleepAfterRestore { scheduleLidCheck() }
        return true
    }

    /// Disabling sleep again or terminating clears `sleepAfterRestore`, which calls
    /// the check off; if sleep is off again for now, the next restore starts a new one.
    private func scheduleLidCheck() {
        lidCheckGeneration += 1
        let generation = lidCheckGeneration
        schedule(nextGrace) { [weak self] in
            guard let self, generation == lidCheckGeneration, sleepAfterRestore, !restorePending else { return }
            sleepAfterRestore = false
            control.sleepIfLidIsClosed()
            idleCheck()
        }
    }

    private func scheduleRetry() {
        guard !retryScheduled else { return }
        retryScheduled = true
        schedule(retryInterval) { [weak self] in
            guard let self else { return }
            retryScheduled = false
            guard !terminating, restorePending, holders.isEmpty else { return }
            restore(sleepingAShutLid: false)
            idleCheck()
        }
    }
}
