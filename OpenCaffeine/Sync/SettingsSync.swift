import Combine
import Foundation

/// Brings a document and the synced file in line, off the main thread.
@MainActor
protocol SettingsFileSyncing: AnyObject {
    /// Starts watching the file. `onChange` may also fire when nothing changed.
    /// `onAccountChange` fires when iCloud Drive may have been turned on or off.
    func start(
        onChange: @escaping @MainActor @Sendable () -> Void,
        onAccountChange: @escaping @MainActor @Sendable () -> Void
    )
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
    /// The Macs that sync, for Settings. Empty while off.
    @Published private(set) var devices: [SyncDevice] = []
    /// This Mac, in `devices`.
    let device: String

    private let settings: AppSettings
    private let synced: [SyncedSetting]
    private let hotKeyChanges: AnyPublisher<Void, Never>
    private let file: SettingsFileSyncing
    private let store: SyncStateStore
    private let now: () -> Date
    private let newOrigin: () -> String
    private let deviceName: () -> String
    /// How profiles are used on this Mac, from `ProfileEngine`.
    private let profiles: ProfileHooks
    /// Read when sync is turned on: asking configd on every sync would be wasted.
    private var localName = ""
    /// Whether this launch put `localName` in the file. Only once: two Macs that ended
    /// up with the same device ID would otherwise rename it back and forth for ever.
    private var nameShared = false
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
    /// The values that came from another Mac since launch.
    private var applied: [String: JSONValue] = [:]

    init(
        settings: AppSettings,
        synced: [SyncedSetting],
        hotKeyChanges: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher(),
        file: SettingsFileSyncing,
        store: SyncStateStore,
        now: @escaping () -> Date = Date.init,
        newOrigin: @escaping () -> String = SyncProfiles.newID,
        device: String = DeviceIdentity.current,
        deviceName: @escaping () -> String = { DeviceIdentity.computerName() },
        profiles: ProfileHooks = ProfileHooks(),
        schedule: @escaping Debouncer.Schedule
    ) {
        self.settings = settings
        self.synced = synced
        self.hotKeyChanges = hotKeyChanges
        self.file = file
        self.store = store
        self.now = now
        self.newOrigin = newOrigin
        self.device = device
        self.deviceName = deviceName
        self.profiles = profiles
        localChange = Debouncer(schedule: schedule)
        retry = Debouncer(schedule: schedule)
    }

    /// Call once at launch. Returns right away; all file work happens later.
    func start() {
        // `settingsDidChange` works out what changed.
        settingsObserver = settings.objectWillChange.merge(with: hotKeyChanges)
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

    /// Whether a setting's value came from another Mac rather than from this one's user,
    /// who then isn't there to answer a question about it.
    func cameFromAnotherMac(_ key: String) -> Bool {
        guard let value = applied[key] else { return false }
        return synced.first { $0.key == key }?.read() == value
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
        localName = deviceName()
        nameShared = false
        publishCatalog()
        run += 1
        status = .waiting
        file.start(
            onChange: { [weak self, run] in
                guard let self, self.run == run else { return }
                fileDidChange()
            },
            onAccountChange: { [weak self, run] in
                guard let self, self.run == run else { return }
                refresh()
            }
        )
        refresh()
    }

    /// Forgets everything, so turning it on again is like the first time.
    /// Stop observing before local defaults disappear. Leave the shared file untouched.
    func detachForRemoval() {
        settingsObserver = nil
        turnOff()
    }

    private func turnOff() {
        run += 1  // discard observer callbacks already queued on the main thread
        state = nil
        applied.removeAll()
        store.save(nil)
        isExchanging = false
        wantsAnother = false
        localChange.cancel()
        retry.cancel()
        file.stop()
        status = .off
        publishCatalog()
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
        guard recordLocalChanges() else { return }
        failures = 0
        exchange()
    }

    /// Returns whether there were any.
    @discardableResult
    private func recordLocalChanges() -> Bool {
        guard var state else { return false }
        state.recordLocalChanges(synced, now: now())
        guard state != self.state else { return false }
        forgetReplacedValues(in: state)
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
            let refused = adopt(document)
            failures = 0
            status = .synced(now(), hotKeyRefused: refused)
        case .failure(let problem):
            status = .problem(problem)
            if !wantsAnother, problem.mayPass, failures < Self.retryDelays.count {
                retryLater(after: Self.retryDelays[failures])
                failures += 1
            }
        }
        if wantsAnother { exchange() }
    }

    /// Returns whether this Mac can't use one of the values. Only a hot key can be refused.
    private func adopt(_ document: SyncDocument) -> Bool {
        guard var state else { return false }
        let adopted = state.adopt(document, settings: synced, now: now())
        forgetReplacedValues(in: state)
        for (key, value) in adopted.applied { applied[key] = value }
        // Profiles of an older version, made before this Mac had any.
        if state.document.entries[LegacyProfiles.libraryKey] == nil {
            if let legacy = LegacyProfiles.library(from: state.document, local: settings.profileSettings) {
                profiles.adoptLegacy(legacy)
            } else if settings.profileLibrary.isEmpty, settings.profileSettings != ProfileSettings(),
                      let row = synced.first(where: { $0.key == LegacyProfiles.libraryKey }), let value = row.current {
                // Before profiles existed a customized Default had no library key.
                state.offer(row.key, value, now: now())
            }
        }
        if profiles.inUse() {
            // So that Settings on the other Macs can list this one, for a "Mac" condition.
            // The name goes out in plain text: it is what the user sees in Sharing
            // settings, not an ID. Older versions read the profile in use; they call
            // Default "Shared".
            let profileKey = SyncProfiles.profileKey(of: device)
            let active = profiles.active()
            let used = JSONValue.string(active == ProfileIDs.defaultID ? SyncProfiles.shared : active)
            if state.document.entries[profileKey]?.value != used {
                state.set(profileKey, to: used, now: now())
            }
            let nameKey = SyncProfiles.deviceNameKey(of: device)
            if !nameShared || state.document.entries[nameKey]?.value?.stringValue == nil {
                state.set(nameKey, to: .string(localName), now: now())
                nameShared = true
            }
        }
        self.state = state
        publishCatalog()
        store.save(state)
        // This Mac had something to add.
        if state.document != document { wantsAnother = true }
        return adopted.refused
    }

    /// Editing back to a value previously received from another Mac is still a local edit.
    private func forgetReplacedValues(in updated: SyncState) {
        applied = applied.filter { key, _ in
            state?.document.entries[key] == updated.document.entries[key]
        }
    }

    private func retryLater(after delay: TimeInterval) {
        retry.run(after: delay) { [weak self] in
            MainActor.assumeIsolated { self?.exchange() }
        }
    }
}

// MARK: Macs

extension SettingsSync {
    /// Takes a Mac that is no longer used, such as one sold, off the list. One that is
    /// still syncing puts itself back.
    func forgetDevice(_ id: String) {
        guard id != device, devices.contains(where: { $0.id == id }) else { return }
        update { state, now in
            state.set(SyncProfiles.profileKey(of: id), to: .null, now: now)
            state.set(SyncProfiles.deviceNameKey(of: id), to: .null, now: now)
        }
        refresh()
    }

    private func update(_ change: (inout SyncState, Date) -> Void) {
        guard var state else { return }
        change(&state, now())
        self.state = state
        store.save(state)
        publishCatalog()
    }

    private func publishCatalog() {
        let devices = (state?.document ?? SyncDocument()).devices
        if devices != self.devices { self.devices = devices }
    }
}

/// What sync needs to know of the profiles on this Mac.
struct ProfileHooks {
    /// Whether any profile was made, so that Macs should show up for "Mac" conditions.
    var inUse: @MainActor () -> Bool = { false }
    /// The profile in use, or `ProfileIDs.defaultID`.
    var active: @MainActor () -> String = { ProfileIDs.defaultID }
    /// Profiles of an older version were found in the file.
    var adoptLegacy: @MainActor (ProfileLibrary) -> Void = { _ in }
}
