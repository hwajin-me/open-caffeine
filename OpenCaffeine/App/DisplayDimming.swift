import AppKit
import Combine

/// Wires "Dim displays when idle" to the running system: builds `DisplayDimmer` with
/// its live parts and tells it when something changes.
@MainActor
final class DisplayDimming {
    private let dimmer: DisplayDimmer
    private let brightness: BrightnessDimmer
    private var observers: Set<AnyCancellable> = []

    init(session: CaffeineSession, settings: AppSettings) {
        let journal = URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "com.opencaffeine.OpenCaffeine")
            .appending(path: "dimmed-displays.json")
        brightness = BrightnessDimmer(
            control: DisplayServicesBrightness(),
            journal: BrightnessJournalFile(url: journal),
            guardian: BrightnessGuardProcess(journal: journal),
            schedule: scheduleOnMainRunLoop
        )
        dimmer = DisplayDimmer(
            conditions: {
                DimConditions(
                    enabled: settings.dimDisplaysWhenIdle,
                    sessionActive: session.state.isActive,
                    delay: settings.dimDelay.timeInterval
                )
            },
            idleTime: IdleTime.current,
            clock: { ProcessInfo.processInfo.systemUptime },
            cover: BlackScreenCover(),
            brightness: brightness,
            assertion: SleepAssertion(reason: "Open Caffeine keeping dimmed displays on"),
            schedule: scheduleOnMainRunLoop
        )
        observe(session: session, settings: settings)
    }

    /// Also when the switch is off: an earlier run may have died with the displays dark.
    func start() {
        brightness.restoreLeftovers()
        dimmer.refresh()
    }

    func appWillTerminate() {
        dimmer.appWillTerminate()
    }

    private func observe(session: CaffeineSession, settings: AppSettings) {
        // Both publish before the new value can be read, so look a moment later. On the
        // main queue, not the run loop, which would wait while a menu is open.
        session.$state.map(\.isActive).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [dimmer] _ in dimmer.refresh() }
            .store(in: &observers)
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .map { settings.dimDisplaysWhenIdle ? settings.dimDelay.rawValue : 0 }
            .removeDuplicates()
            .sink { [dimmer] _ in dimmer.refresh() }
            .store(in: &observers)

        on(NSApplication.didChangeScreenParametersNotification, from: .default) { $0.displaysDidChange() }
        let workspace = NSWorkspace.shared.notificationCenter
        on(NSWorkspace.screensDidSleepNotification, from: workspace) { $0.block(.displaysAsleep) }
        on(NSWorkspace.screensDidWakeNotification, from: workspace) { $0.unblock(.displaysAsleep) }
        on(NSWorkspace.willSleepNotification, from: workspace) { $0.block(.macAsleep) }
        on(NSWorkspace.didWakeNotification, from: workspace) { $0.unblock(.macAsleep) }
        on(NSWorkspace.sessionDidResignActiveNotification, from: workspace) { $0.block(.otherUser) }
        on(NSWorkspace.sessionDidBecomeActiveNotification, from: workspace) { $0.unblock(.otherUser) }
    }

    /// Handled right where it is posted: there is no "later" when the Mac is about to sleep.
    private func on(
        _ name: Notification.Name, from center: NotificationCenter, do action: @escaping (DisplayDimmer) -> Void
    ) {
        center.publisher(for: name).sink { [dimmer] _ in action(dimmer) }.store(in: &observers)
    }
}
