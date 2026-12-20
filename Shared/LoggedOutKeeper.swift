import Foundation
import os.log

/// Who wants the Mac awake while nobody is logged in: their user IDs in a root-owned
/// file, so it holds at the login window, after a restart and with the app not running.
struct LoggedOutUsers {
    let url: URL

    var all: Set<UInt32> {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(Set<UInt32>.self, from: data)) ?? []
    }

    /// Removes the file once nobody is left in it.
    func save(_ users: Set<UInt32>) throws {
        let files = FileManager.default
        guard !users.isEmpty else {
            if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
            rmdir(url.deletingLastPathComponent().path)  // stays if it isn't empty
            return
        }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(users.sorted()).write(to: url, options: .atomic)
    }
}

/// "Stay awake while logged out": the app can't run while its user is logged out, so the
/// helper holds sleep itself, as one more holder in `SleepHelperCore`. Only while nobody
/// is logged in (macOS's own setup user doesn't count), and never on a low battery or a
/// hot Mac. After a login it holds on for `handover`, until the app has taken over; and when
/// the app goes away for as long, as it quits a while before its user is logged out.
final class LoggedOutKeeper {
    /// Connections count from 1.
    static let holder = 0

    private let core: SleepHelperCore
    private let store: LoggedOutUsers
    private let someoneIsLoggedIn: () -> Bool
    private let pauseReason: () -> LidSleepPauseReason?
    private let now: () -> TimeInterval
    private let handover: TimeInterval
    private let log = Logger(subsystem: "com.opencaffeine.helper", category: "logged-out")

    private var users: Set<UInt32>
    private var isHolding = false
    /// When a hold began to count down because someone is logged in.
    private var loggedInSince: TimeInterval?
    /// After macOS refused: each try may block for seconds.
    private var nextTry: TimeInterval = 0
    static let retryInterval: TimeInterval = 60

    init(
        core: SleepHelperCore,
        store: LoggedOutUsers,
        handover: TimeInterval = 60,
        userExists: (UInt32) -> Bool,
        someoneIsLoggedIn: @escaping () -> Bool,
        pauseReason: @escaping () -> LidSleepPauseReason?,
        now: @escaping () -> TimeInterval
    ) {
        self.core = core
        self.store = store
        self.handover = handover
        self.someoneIsLoggedIn = someoneIsLoggedIn
        self.pauseReason = pauseReason
        self.now = now
        users = store.all.filter(userExists)  // not an account deleted since
    }

    var isOn: Bool { !users.isEmpty }

    /// - Returns: whether it was saved.
    func set(_ on: Bool, for user: UInt32) -> Bool {
        var changed = users
        if on { changed.insert(user) } else { changed.remove(user) }
        if changed != users {
            do {
                try store.save(changed)
            } catch {
                log.error("Could not save the logged-out setting: \(String(describing: error), privacy: .public)")
                return false
            }
            users = changed
        }
        evaluate()
        return true
    }

    /// The app was deleted, or is about to be.
    func forgetEveryone() -> Bool {
        users = []
        evaluate()
        do {
            try store.save([])
            return true
        } catch {
            log.error("Could not delete the logged-out setting: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// An app that held sleep went away; see `handover`.
    func holderLost() {
        guard isOn, !isHolding, pauseReason() == nil else { return }
        loggedInSince = now()
        hold()
    }

    /// Call when someone logs in or out, and now and then for the battery and the heat.
    func evaluate() {
        guard isOn || isHolding else { return }
        let wanted = shouldHold()
        guard wanted != isHolding else { return }
        if wanted {
            guard now() >= nextTry else { return }
            hold()
        } else {
            isHolding = false  // the core retries a failed restore itself
            _ = core.request(false, by: Self.holder)
        }
        log.notice("Nobody logged in: \(self.isHolding ? "keeping the Mac awake" : "not holding", privacy: .public)")
    }

    private func hold() {
        isHolding = core.request(true, by: Self.holder)
        if !isHolding { nextTry = now() + Self.retryInterval }
    }

    private func shouldHold() -> Bool {
        guard isOn else { return false }
        if someoneIsLoggedIn() {
            guard isHolding else { return false }
            let since = loggedInSince ?? now()
            loggedInSince = since
            guard now() - since < handover else { return false }
        } else {
            loggedInSince = nil
        }
        return pauseReason() == nil
    }
}
