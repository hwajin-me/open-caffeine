#if DEBUG
import Combine
import SwiftUI

// Each Canvas owns its models. Change these presets to try new content in Live Preview.
@MainActor
final class SettingsSamples: ObservableObject {
    let settings: AppSettings
    let sync: SettingsSync
    let engine: ProfileEngine
    let sources = SystemConditionSources(sampleCoordinate: .init(latitude: 37.5665, longitude: 126.978))
    let feedback: FeedbackViewModel
    let login = LoginItemManager(service: SampleLogin())
    let updater = SampleUpdater()
    let populated: Bool
    private(set) var dockVisible = false
    private var helper: LidHelperState

    func showDock(_ visible: Bool) { dockVisible = visible }

    var maintenance: MaintenanceActions {
        MaintenanceActions(reinstallHelper: { self.helper = .installed }, helperState: { self.helper })
    }
    private let suite = "Canvas." + UUID().uuidString
    private let defaults: UserDefaults

    init(populated: Bool = true) {
        self.populated = populated
        helper = populated ? .installed : .failed
        guard let store = UserDefaults(suiteName: suite) else { preconditionFailure() }
        defaults = store
        settings = AppSettings(defaults: store)
        sync = SettingsSync(
            settings: settings, synced: [], file: SampleFile(), store: SyncStateStore(defaults: store),
            device: "studio", deviceName: { "Studio Mac" }, schedule: { _, _ in }
        )
        engine = ProfileEngine(settings: settings, sources: sources, device: "studio", tick: { _, _ in
            AnyCancellable {}
        })
        feedback = FeedbackViewModel(
            service: SampleFeedback(),
            draft: populated ? FeedbackDraft(rating: 4, comment: "Please add a 45 minute preset.") : FeedbackDraft(),
            loadScreenshot: { _ in nil }
        )
        if populated {
            settings.showCountdown = true
            settings.defaultDuration = .minutes(45)
            updater.readyVersion = "2.4.0"
            for name in ["Studio", "Presentations on an external display", "Travel"] {
                _ = engine.createProfile(named: name)
            }
            engine.update(profile)
        }
    }

    deinit { defaults.removePersistentDomain(forName: suite) }

    var profile: Profile {
        var draft = engine.library.profiles.first ?? Profile(name: "Studio", settings: settings.profileSettings)
        draft.conditions = Self.conditions
        return draft
    }

    static var conditions: [ProfileCondition] {
        ProfileRuleKind.allCases.map {
            ProfileCondition(rule: $0.newRule(device: "studio", network: "Studio"))
        }
    }

    @ViewBuilder
    func detail(_ tab: Binding<SettingsTab>) -> some View {
        switch tab.wrappedValue {
        case .general:
            GeneralSettingsView(settings: settings, loginItem: login,
                                onDockVisibilityChange: showDock, isVisible: true, sync: sync, sampleShortcut: "⌥⌘C")
        case .appearance:
            AppearanceSettingsView(settings: settings)
        case .profiles:
            ProfilesSettingsView(engine: engine, sync: sync, sources: sources)
        case .sessions:
            DurationSettingsView(settings: settings, tab: tab, isVisible: false, hasBattery: populated)
        case .updates:
            UpdatesSettingsView(settings: settings, updater: updater)
        case .maintenance:
            MaintenanceSettingsView(maintenance: maintenance, isVisible: true)
        case .feedback:
            FeedbackSettingsView(model: feedback)
        }
    }
}

struct SettingsCanvas: View {
    @StateObject private var samples: SettingsSamples
    @State private var tab: SettingsTab
    let window: Bool

    init(_ tab: SettingsTab, populated: Bool = true, window: Bool = false) {
        _samples = StateObject(wrappedValue: SettingsSamples(populated: populated))
        _tab = State(initialValue: tab)
        self.window = window
    }

    var body: some View {
        Group {
            if window {
                PreferencesScene(samples: samples)
            } else {
                samples.detail($tab)
            }
        }
        .frame(width: window ? SettingsWindowSize.width : 510, height: SettingsWindowSize.height)
    }
}

final class SampleUpdater: SoftwareUpdating {
    let canCheckForUpdates = true
    @Published var lastUpdateCheckDate: Date?
    @Published var automaticallyChecksForUpdates = true
    @Published var automaticallyInstallsUpdates = false
    @Published var readyVersion: String?
    func checkForUpdates() { lastUpdateCheckDate = Date() }
    func installReadyUpdate() { readyVersion = nil }
    func updateChannelDidChange() {}
}

private final class SampleLogin: LoginItemControlling {
    var state = LoginItemState.notRegistered
    func register() { state = .enabled }
    func unregister() { state = .notRegistered }
}

final class SampleFile: SettingsFileSyncing {
    func start(onChange: @escaping @MainActor @Sendable () -> Void,
               onAccountChange: @escaping @MainActor @Sendable () -> Void) {}
    func stop() {}
    func exchange(_ local: SyncDocument, completion: @escaping @MainActor (Result<SyncDocument, SyncProblem>) -> Void) {
        completion(.success(local))
    }
}

private struct SampleFeedback: FeedbackSubmitting {
    func uploadScreenshot(_ screenshot: PendingScreenshot) async throws -> ScreenshotRef { throw CancellationError() }
    func submit(rating: Int?, comment: String?, email: String?, screenshots: [ScreenshotRef]) async throws -> String {
        "PREVIEW-001"
    }
}
#endif
