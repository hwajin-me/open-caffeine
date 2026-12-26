import Foundation
import os.log

/// Tells the helper whether to keep the Mac awake while nobody is logged in. The helper
/// remembers it and does the rest (`LoggedOutKeeper`); this only makes sure it knows, and
/// that it runs: it has to be there already when the app quits because of a logout.
final class LoggedOutAwakeController {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    /// launchd may be unable to start the helper, and then nothing answers at all.
    static let replyTimeout: TimeInterval = 15

    /// A request that makes the helper drop the connection also interrupts a session's
    /// hold for a moment, so don't keep doing that often.
    static let longestDelay: TimeInterval = 900

    private let wanted: () -> Bool
    private let helperIsApproved: () -> Bool
    /// Whether the helper has something saved, so a Mac that never used this isn't asked.
    private let mayBeSaved: () -> Bool
    private let send: (Bool, @escaping (Bool) -> Void) -> Void
    private let schedule: Scheduler
    /// What is being told, for the log.
    private let name: String
    private let log = Logger(subsystem: "com.opencaffeine", category: "lid")

    private var confirmed: Bool?
    private var inFlight: Bool?
    /// The value last sent. A different one goes out at once, even while a retry waits:
    /// the user who just turned this on shouldn't wait out the last failures' delay.
    private var attempted: Bool?
    /// Bumped with every request and when the helper is lost: a late reply says nothing.
    private var generation = 0
    private var failures = 0
    private var retryPending = false
    private var removing = false
    private let retryTimer: Rescheduler

    init(
        wanted: @escaping () -> Bool,
        helperIsApproved: @escaping () -> Bool,
        mayBeSaved: @escaping () -> Bool,
        send: @escaping (Bool, @escaping (Bool) -> Void) -> Void,
        schedule: @escaping Scheduler,
        name: String = "Logged-out"
    ) {
        self.name = name
        self.wanted = wanted
        self.helperIsApproved = helperIsApproved
        self.mayBeSaved = mayBeSaved
        self.send = send
        self.schedule = schedule
        retryTimer = Rescheduler(schedule)
    }

    /// Cheap when nothing changed.
    func refresh() {
        guard !removing else { return }
        let value = wanted()
        if confirmed == nil, !value, !mayBeSaved() { confirmed = false }
        guard inFlight == nil, !retryPending || value != attempted, value != confirmed, helperIsApproved() else {
            return
        }
        if attempted != value {
            // A fresh choice should not inherit the old choice's long backoff.
            failures = 0
            retryPending = false
            retryTimer.cancel()
        }
        inFlight = value
        attempted = value
        generation += 1
        let sent = generation
        schedule(Self.replyTimeout) { [weak self] in
            guard let self, sent == generation, inFlight != nil else { return }
            helperLost()
        }
        send(value) { [weak self] saved in
            guard let self, sent == generation else { return }
            inFlight = nil
            guard saved else { return retry() }
            failures = 0
            confirmed = value
            refresh()  // the switch may have moved meanwhile
        }
    }

    /// The helper is gone, or restarted: it may not be running anymore.
    /// Only a request that got no answer counts as a failure: a helper that restarted
    /// while nothing was asked of it just needs to be told again.
    func helperLost() {
        guard !removing else { return }
        let wasAsking = inFlight != nil
        generation += 1
        inFlight = nil
        confirmed = nil
        retry(counting: wasAsking)
    }

    /// A retry or an old reply must not repopulate the helper's files during removal.
    func setRemoving(_ active: Bool) {
        removing = active
        generation += 1
        retryTimer.cancel()
        retryPending = false
        failures = 0
        inFlight = nil
        confirmed = nil
        if !active { refresh() }
    }

    private func retry(counting: Bool = true) {
        guard !retryPending else { return }
        if counting { failures += 1 }
        log.notice("\(self.name, privacy: .public) setting not confirmed (\(self.failures)x); trying again")
        retryPending = true
        retryTimer.after(min(Self.longestDelay, pow(2, Double(max(failures, 1))))) { [weak self] in
            guard let self else { return }
            retryPending = false
            refresh()
        }
    }
}
