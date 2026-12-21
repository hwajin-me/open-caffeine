import Combine
import Foundation

/// Reads what conditions look at. The real one is `SystemConditionSources`.
@MainActor
protocol ConditionReading: AnyObject {
    /// Fires when something may have changed without the clock: the Focus, a new location.
    var changes: AnyPublisher<Void, Never> { get }
    /// Starts or stops what only some conditions need, such as following the location.
    func prepare(_ needs: ConditionNeeds)
    func read(_ needs: ConditionNeeds, device: String) -> ConditionContext
}

/// Picks this Mac's profile and keeps the settings in line with it.
///
/// The settings in `AppSettings` are always those of the profile in use, so the rest of
/// the app reads them as before. A change made to them elsewhere, say in the menu, is a
/// change to that profile. Picking another profile puts its settings in.
@MainActor
final class ProfileEngine: ObservableObject {
    /// How often conditions are read again. The schedule needs no more than this.
    static let interval: TimeInterval = 20

    @Published private(set) var library: ProfileLibrary
    /// The profile in use, or `ProfileIDs.defaultID`.
    @Published private(set) var active = ProfileIDs.defaultID
    @Published private(set) var context: ConditionContext

    let device: String
    private let settings: AppSettings
    private let sources: ConditionReading
    private let tick: (TimeInterval, @escaping @MainActor () -> Void) -> AnyCancellable
    private var observers = Set<AnyCancellable>()
    private var ticker: AnyCancellable?
    private var needs: ConditionNeeds = []
    /// The library as last read from or written to the settings.
    private var savedText: String

    init(
        settings: AppSettings,
        sources: ConditionReading,
        device: String = DeviceIdentity.current,
        tick: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> AnyCancellable
    ) {
        self.settings = settings
        self.sources = sources
        self.device = device
        self.tick = tick
        savedText = settings.profileLibrary
        library = ProfileLibrary(text: settings.profileLibrary)
            ?? ProfileLibrary(defaultSettings: settings.profileSettings)
        context = ConditionContext(device: device, date: Date())
    }

    var selection: ProfileSelection { ProfileSelection(raw: settings.profileSelection) }

    /// Call once at launch.
    func start() {
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.settingsDidChange() } }
            .store(in: &observers)
        sources.changes.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.evaluate() } }
            .store(in: &observers)
        reload()
    }

    /// Reads the conditions again, and uses the profile they pick.
    func evaluate() {
        let context = sources.read(needs, device: device)
        // Each tick has a new time; republishing for that alone would redraw Settings
        // every tick. The minute is what schedules look at.
        if !context.isSame(as: self.context) { self.context = context }
        let picked = ProfileMatcher.active(in: library, selection: selection, context: self.context)
        if picked != active { active = picked }
        applyActiveSettings()
    }

    // MARK: Editing

    func select(_ selection: ProfileSelection) {
        guard selection != self.selection else { return }
        settings.profileSelection = selection.raw
        evaluate()
    }

    /// Whether `name` can name `profile` (`nil` for a new one): not blank, not "Default",
    /// and not the name of another profile.
    func canUseName(_ name: String, for profile: String? = nil) -> Bool {
        guard let name = SyncProfiles.cleanName(name), name.caseInsensitiveCompare("Default") != .orderedSame
        else { return false }
        return !library.profiles.contains { $0.id != profile && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// A new profile, last in order, with the settings in use now. Returns its ID.
    @discardableResult
    func createProfile(named name: String, copying source: String? = nil) -> String? {
        guard canUseName(name), let name = SyncProfiles.cleanName(name) else { return nil }
        // The settings in use are those of the active profile.
        var profile = Profile(name: name, settings: settings.profileSettings)
        if let original = source.flatMap({ id in library.profiles.first { $0.id == id } }) {
            profile.match = original.match
            profile.conditions = original.conditions.map { ProfileCondition(negated: $0.negated, rule: $0.rule) }
            profile.settings = original.settings
            profile.isEnabled = original.isEnabled
        }
        change { $0.profiles.append(profile) }
        return profile.id
    }

    /// Replaces a profile with an edited copy. The name must still be usable.
    func update(_ profile: Profile) {
        guard let index = library.profiles.firstIndex(where: { $0.id == profile.id }),
              canUseName(profile.name, for: profile.id), let name = SyncProfiles.cleanName(profile.name) else { return }
        var profile = profile
        profile.name = name
        profile.settings.dimDelaySeconds = ProfileSettings.clampedDelay(profile.settings.dimDelaySeconds)
        change { $0.profiles[index] = profile }
    }

    func updateDefault(_ settings: ProfileSettings) {
        var settings = settings
        settings.dimDelaySeconds = ProfileSettings.clampedDelay(settings.dimDelaySeconds)
        change { $0.defaultSettings = settings }
    }

    /// A Mac set to always use it goes back to choosing by conditions.
    func delete(_ id: String) {
        guard library.profiles.contains(where: { $0.id == id }) else { return }
        change { $0.profiles.removeAll { $0.id == id } }
        if selection == .fixed(id) { select(.automatic) }
    }

    /// Moves a profile earlier (`-1`) or later (`1`) in the order they are tried.
    func move(_ id: String, by offset: Int) {
        guard let index = library.profiles.firstIndex(where: { $0.id == id }),
              library.profiles.indices.contains(index + offset) else { return }
        change { $0.profiles.swapAt(index, index + offset) }
    }

    /// Replaces every profile with the ones another version kept in the synced file, if
    /// this Mac has none of its own yet.
    func adoptLegacy(_ imported: ProfileLibrary) {
        guard library.profiles.isEmpty, !imported.profiles.isEmpty else { return }
        change { $0 = imported }
    }

    // MARK: Internals

    private func change(_ edit: (inout ProfileLibrary) -> Void) {
        var library = self.library
        edit(&library)
        guard library != self.library else { return }
        self.library = library
        save()
        reload()
    }

    private func save() {
        savedText = library.text
        settings.profileLibrary = savedText
    }

    /// Starts what the profiles need, and picks the profile again.
    func reload() {
        let needs = ConditionNeeds(library.profiles)
        if needs != self.needs {
            self.needs = needs
            sources.prepare(needs)
        }
        let conditional = library.profiles.contains { $0.isEnabled && !$0.conditions.isEmpty }
        if conditional, ticker == nil {
            ticker = tick(Self.interval) { [weak self] in self?.evaluate() }
        } else if !conditional {
            ticker = nil
        }
        evaluate()
    }

    /// Called on the main queue after any setting changed.
    func settingsDidChange() {
        if settings.profileLibrary != savedText {
            // From another Mac, or written by another copy of the settings.
            savedText = settings.profileLibrary
            if let library = ProfileLibrary(text: savedText), library != self.library {
                self.library = library
                reload()
            }
            return
        }
        if ProfileMatcher.active(in: library, selection: selection, context: context) != active {
            evaluate()  // the selection changed
            return
        }
        // A setting of the profile in use was changed outside the Profiles tab.
        let live = settings.profileSettings
        guard library.settings(of: active) != live else { return }
        var library = self.library
        library.setSettings(live, of: active)
        self.library = library
        save()
    }

    private func applyActiveSettings() {
        guard let wanted = library.settings(of: active), settings.profileSettings != wanted else { return }
        settings.profileSettings = wanted
    }
}
