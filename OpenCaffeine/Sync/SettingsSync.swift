import Combine
import Foundation

/// Brings a document and the synced file in line, off the main thread.
@MainActor
protocol SettingsFileSyncing: AnyObject {
    /// Starts watching the file. `onChange` may also fire when nothing changed.
    func start(onChange: @escaping @MainActor @Sendable () -> Void)
    /// Stops watching, and gives up on an exchange that is still waiting.
    func stop()
    /// Merges `local` with the file, writes the file if that changes it, and returns
    /// the result. One at a time.
    func exchange(
        _ local: SyncDocument, completion: @escaping @MainActor (Result<SyncDocument, SyncProblem>) -> Void
    )
}

/// Keeps some settings the same on the user's Macs, through a file in iCloud Drive.
///
/// Touches the file only while the switch in Settings is on. There is no polling: it
/// syncs at launch, when a setting changes, when the file changes, and when `refresh`
/// is called. `SyncState` decides what changed and `SyncEntry` which change wins.
@MainActor
final class SettingsSync: ObservableObject {
    /// Long enough to cover a slider drag.
    static let quietTime: TimeInterval = 1
    /// After a failure that may pass. Then it waits for the next change or `refresh`.
    static let retryDelays: [TimeInterval] = [10, 60, 300, 1800]

    @Published private(set) var status = SyncStatus.off

    private let settings: AppSettings
    private let synced: [SyncedSetting]
    private let file: SettingsFileSyncing
    private let store: SyncStateStore
    private let now: () -> Date
    private let newOrigin: () -> String
    private let localChange: Debouncer
    private let retry: Debouncer

    private var settingsObserver: AnyCancellable?
    /// `nil` while sync is off.
    private var state: SyncState?
    /// Counts the times sync was turned on, to drop answers from before.
    private var run = 0
    private var isExchanging = false
    private var wantsAnother = false
    private var failures = 0

    init(
        settings: AppSettings,
        synced: [SyncedSetting],
        file: SettingsFileSyncing,
        store: SyncStateStore,
        now: @escaping () -> Date = Date.init,
        newOrigin: @escaping () -> String = { String(UUID().uuidString.prefix(8)).lowercased() },
        schedule: @escaping Debouncer.Schedule
    ) {
        self.settings = settings
        self.synced = synced
        self.file = file
        self.store = store
        self.now = now
        self.newOrigin = newOrigin
        localChange = Debouncer(schedule: schedule)
        retry = Debouncer(schedule: schedule)
    }

    /// Call once at launch. Returns right away; all file work happens later.
    func start() {
        // Also fires for the hot key, which shares the settings' store, and for
        // unrelated preferences: `settingsDidChange` works out what it was.
        settingsObserver = settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.settingsDidChange() }
        settingsDidChange()
    }

    /// Something happened that may have changed the file or the access to it.
    func refresh() {
        guard state != nil else { return }
        failures = 0
        recordLocalChanges()
        exchange()
    }

    /// Notes changes from the last moments, with their time. The file gets them at the
    /// next launch: quitting doesn't wait for iCloud.
    func appWillTerminate() {
        recordLocalChanges()
    }

    func settingsDidChange() {
        switch (settings.syncWithICloud, state != nil) {
        case (true, false): turnOn()
        case (false, true): turnOff()
        case (true, true):
            localChange.run(after: Self.quietTime) { [weak self] in
                MainActor.assumeIsolated { self?.shareLocalChanges() }
            }
        case (false, false): break
        }
    }

    private func turnOn() {
        // Saved state means sync was already on before this launch.
        var state = store.load() ?? SyncState(origin: newOrigin(), settings: synced)
        state.startTracking(synced)
        self.state = state
        run += 1
        status = .waiting
        file.start { [weak self] in self?.fileDidChange() }
        refresh()
    }

    /// Forgets everything, so turning it on again is like the first time.
    private func turnOff() {
        state = nil
        store.save(nil)
        isExchanging = false
        wantsAnother = false
        localChange.cancel()
        retry.cancel()
        file.stop()
        status = .off
    }

    private func fileDidChange() {
        // A failed write can itself look like a change. Answering that at once would fail
        // again and again, so a retry is either waiting already or comes much later.
        guard failures == 0 else {
            if failures == Self.retryDelays.count { retryLater(after: Self.retryDelays[failures - 1]) }
            return
        }
        recordLocalChanges()
        exchange()
    }

    private func shareLocalChanges() {
        if recordLocalChanges() { refresh() }
    }

    /// Returns whether there were any.
    @discardableResult
    private func recordLocalChanges() -> Bool {
        guard var state else { return false }
        state.recordLocalChanges(synced, now: now())
        guard state != self.state else { return false }
        self.state = state
        store.save(state)
        return true
    }

    private func exchange() {
        guard let state else { return }
        guard !isExchanging else {
            wantsAnother = true
            return
        }
        isExchanging = true
        wantsAnother = false
        retry.cancel()
        file.exchange(state.document) { [weak self, run] result in
            guard let self, self.state != nil, run == self.run else { return }
            self.isExchanging = false
            self.finish(result)
        }
    }

    private func finish(_ result: Result<SyncDocument, SyncProblem>) {
        switch result {
        case .success(let document):
            adopt(document)
            failures = 0
            status = .synced(now())
        case .failure(let problem):
            status = .problem(problem)
            if !wantsAnother, problem.mayPass, failures < Self.retryDelays.count {
                retryLater(after: Self.retryDelays[failures])
                failures += 1
            }
        }
        if wantsAnother { exchange() }
    }

    private func adopt(_ document: SyncDocument) {
        guard var state else { return }
        state.adopt(document, settings: synced, now: now())
        self.state = state
        store.save(state)
        // This Mac had something to add.
        if state.document != document { wantsAnother = true }
    }

    private func retryLater(after delay: TimeInterval) {
        retry.run(after: delay) { [weak self] in
            MainActor.assumeIsolated { self?.exchange() }
        }
    }
}
