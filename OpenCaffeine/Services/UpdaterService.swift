import Combine
import Sparkle

/// What the Updates settings tab needs from the updater.
@MainActor
protocol SoftwareUpdating: ObservableObject {
    var canCheckForUpdates: Bool { get }
    var lastUpdateCheckDate: Date? { get }
    var automaticallyChecksForUpdates: Bool { get set }
    /// Download updates without asking and install them while nobody uses the Mac.
    var automaticallyInstallsUpdates: Bool { get set }
    /// The version that is downloaded and waits to be installed.
    var readyVersion: String? { get }
    func checkForUpdates()
    func installReadyUpdate()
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
    /// Whether a downloaded update may replace the running app now; see `UpdateInstallPolicy`.
    var mayInstallNow: () -> Bool = { false }

    @Published private(set) var readyVersion: String?
    private var installReady: (() -> Void)?
    private var installTimer: Timer?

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

    /// Sparkle's own preference: its update window offers the same choice.
    var automaticallyInstallsUpdates: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    /// Replaces and reopens the app; a running session goes on.
    func installReadyUpdate() {
        installReady?()
    }

    /// Sparkle installs it when the app quits; this doesn't wait for that.
    private func updateIsReady(_ version: String, install: @escaping () -> Void) {
        readyVersion = version
        installReady = install
        installTimer?.invalidate()
        let timer = Timer(timeInterval: UpdateInstallPolicy.checkInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.automaticallyInstallsUpdates, self.mayInstallNow() else { return }
                self.installReadyUpdate()
            }
        }
        timer.tolerance = UpdateInstallPolicy.checkInterval / 4
        RunLoop.main.add(timer, forMode: .common)
        installTimer = timer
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
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        MainActor.assumeIsolated { updateIsReady(item.displayVersionString, install: immediateInstallHandler) }
        return true
    }

    nonisolated func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: (any Error)?
    ) {
        MainActor.assumeIsolated {
            lastUpdateCheckDate = controller.updater.lastUpdateCheckDate
            // The check that had an update ready is over without installing it.
            readyVersion = nil
            installReady = nil
            installTimer?.invalidate()
        }
    }
}
