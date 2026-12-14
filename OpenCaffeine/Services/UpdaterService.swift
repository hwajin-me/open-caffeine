import Combine
import Sparkle

/// What the Updates settings tab needs from the updater.
@MainActor
protocol SoftwareUpdating: ObservableObject {
    var canCheckForUpdates: Bool { get }
    var lastUpdateCheckDate: Date? { get }
    var automaticallyChecksForUpdates: Bool { get set }
    func checkForUpdates()
    func updateChannelDidChange()
}

/// Wraps Sparkle's standard updater so the Updates preferences tab can drive
/// real update checks. Reads `SUFeedURL` / `SUPublicEDKey` from Info.plist.
/// Thin Sparkle shell — excluded from the coverage gate.
@MainActor
final class UpdaterService: NSObject, SoftwareUpdating {
    static let shared = UpdaterService()

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var lastUpdateCheckDate: Date?

    /// Sparkle is about to quit the app to install an update and open it again.
    var onWillRelaunch: (() -> Void)?

    private var controller: SPUStandardUpdaterController!
    private var cancellables: Set<AnyCancellable> = []

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(
            startingUpdater: false,  // see `start(automaticallyChecks:)`
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        lastUpdateCheckDate = controller.updater.lastUpdateCheckDate
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] canCheck in self?.canCheckForUpdates = canCheck }
            .store(in: &cancellables)
    }

    /// Starts the updater. The preference comes first: a started updater with automatic
    /// checks on may check right away, even if the user turned them off.
    func start(automaticallyChecks: Bool) {
        automaticallyChecksForUpdates = automaticallyChecks
        controller.startUpdater()
    }

    /// User-initiated check — shows Sparkle's standard progress/result window.
    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Sparkle asks for the channels on each check; this only re-plans the next one.
    func updateChannelDidChange() {
        controller.updater.resetUpdateCycleAfterShortDelay()
    }
}

// Sparkle calls its delegate on the main thread.
extension UpdaterService: SPUUpdaterDelegate {
    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        MainActor.assumeIsolated { AppSettings.shared.updateChannel.sparkleChannels }
    }

    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { onWillRelaunch?() }
    }

    nonisolated func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: (any Error)?
    ) {
        MainActor.assumeIsolated { lastUpdateCheckDate = controller.updater.lastUpdateCheckDate }
    }
}
