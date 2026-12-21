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
    /// What the synced file says about profiles and Macs, for Settings. Empty while off.
    @Published private(set) var profiles: [SyncProfile] = []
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
            onChange: { [weak self] in self?.fileDidChange() },
            onAccountChange: { [weak self] in self?.refresh() }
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
        state = nil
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
        remember(adopted)
        if state.document.isDeleted(settings.syncProfile) {
            settings.syncProfile = SyncProfiles.shared
            remember(state.adopt(state.document, settings: synced, now: now()))
        }
        if settings.syncProfile != SyncProfiles.shared || !state.document.profiles.isEmpty {
            // So that Settings on the other Macs can list this one. The name goes out in
            // plain text: it is what the user sees in Sharing settings, not an ID.
            let profileKey = SyncProfiles.profileKey(of: device)
            state.offer(profileKey, .string(settings.syncProfile), now: now())
            // Another Mac forgot this one, which is still in use: it comes back.
            if state.document.entries[profileKey]?.value == .null {
                state.set(profileKey, to: .string(settings.syncProfile), now: now())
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

    private func remember(_ adopted: SyncState.Adopted) {
        applied.merge(adopted.applied) { $1 }
    }

    private func retryLater(after delay: TimeInterval) {
        retry.run(after: delay) { [weak self] in
            MainActor.assumeIsolated { self?.exchange() }
        }
    }
}

// MARK: Profiles

extension SettingsSync {
    /// The profile this Mac uses, `SyncProfiles.shared` included. Its settings change
    /// right away to what this Mac last knew of it, even with iCloud out of reach.
    func useProfile(_ profile: String) {
        guard state != nil, profile != settings.syncProfile else { return }
        // Changes made before the switch belong to the profile they were made in.
        recordLocalChanges()
        settings.syncProfile = profile
        applyKnownValues()
        refresh()
    }

    /// Whether `name` can name `profile` (`nil` for a new one): not blank, and not the
    /// name of another profile, which the picker couldn't tell apart.
    func canUseName(_ name: String, for profile: String? = nil) -> Bool {
        guard let name = SyncProfiles.cleanName(name) else { return false }
        return !profiles.contains { $0.id != profile && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Makes a profile from this Mac's settings, and uses it.
    func createProfile(named name: String) {
        guard state != nil, canUseName(name), let name = SyncProfiles.cleanName(name) else { return }
        recordLocalChanges()
        let profile = SyncProfiles.newID()
        let onShared = settings.syncProfile == SyncProfiles.shared
        update { state, now in
            state.set(SyncProfiles.nameKey(of: profile), to: .string(name), now: now)
            // All of them, not only those changed from the default: every Mac that joins
            // later should end up with the same values.
            for setting in synced where setting.profile != nil {
                guard let current = setting.current else { continue }
                state.set(SyncProfiles.key(setting.key, in: profile), to: current, now: now)
                // Shared leaves out defaults. A Mac coming back to it would offer the
                // values of the profile it comes from instead, so they go in now.
                if onShared { state.offer(setting.key, current, now: now) }
            }
        }
        settings.syncProfile = profile
        refresh()
    }

    /// Only a profile that is still there: a name newer than its deletion would bring it
    /// back without the Macs that used it.
    func renameProfile(_ profile: String, to name: String) {
        guard profiles.contains(where: { $0.id == profile }), canUseName(name, for: profile),
              let name = SyncProfiles.cleanName(name) else { return }
        update { state, now in state.set(SyncProfiles.nameKey(of: profile), to: .string(name), now: now) }
        refresh()
    }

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

    /// Macs that use it go back to Shared when they next sync. Its settings stay in the
    /// file, where older versions keep them anyway.
    func deleteProfile(_ profile: String) {
        guard profile != SyncProfiles.shared else { return }
        recordLocalChanges()
        update { state, now in state.set(SyncProfiles.nameKey(of: profile), to: .null, now: now) }
        if settings.syncProfile == profile {
            settings.syncProfile = SyncProfiles.shared
            applyKnownValues()
        }
        refresh()
    }

    /// Brings the settings in line with the file as this Mac last knew it.
    private func applyKnownValues() {
        guard var state else { return }
        remember(state.adopt(state.document, settings: synced, now: now()))
        self.state = state
        store.save(state)
        publishCatalog()
    }

    private func update(_ change: (inout SyncState, Date) -> Void) {
        guard var state else { return }
        change(&state, now())
        self.state = state
        store.save(state)
        publishCatalog()
    }

    private func publishCatalog() {
        let document = state?.document ?? SyncDocument()
        let profiles = document.profiles, devices = document.devices
        if profiles != self.profiles { self.profiles = profiles }
        if devices != self.devices { self.devices = devices }
    }
}
