import AppKit
import Combine

/// Wires "Dim displays when idle" to the running system: builds `DisplayDimmer` with
/// its live parts and tells it when something changes.
@MainActor
final class DisplayDimming {
    private let dimmer: DisplayDimmer
    private let brightness: BrightnessDimmer
    private let registrar: BrightnessAgentRegistrar
    private let deviceInput = DeviceInputMonitor()
    private var observers: Set<AnyCancellable> = []

    init(session: CaffeineSession, settings: AppSettings) {
        let journal = BrightnessJournalFile(url: AppFiles.brightnessJournal)
        let agent = BrightnessAgentRegistration()
        registrar = BrightnessAgentRegistrar(
            service: agent, isRestored: { journal.load() == nil }, schedule: scheduleOnMainRunLoop
        )
        brightness = BrightnessDimmer(
            control: DisplayServicesBrightness(),
            journal: journal,
            guardian: BrightnessAgentClient(
                enabled: { agent.status == .enabled }, connect: BrightnessAgentRegistration.connect
            ),
            clock: { ProcessInfo.processInfo.systemUptime },  // stands still in sleep, like the agent's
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
            idleTime: { [deviceInput] in
                // With a working tap the counters, 76 reads, aren't needed at all.
                guard settings.ignoreAutomationInput,
                      let deviceIdle = deviceInput.deviceIdleTime(counters: IdleTime.current())
                else { return IdleTime.current() }
                return deviceIdle
            },
            clock: { ProcessInfo.processInfo.systemUptime },
            cover: BlackScreenCover(),
            brightness: brightness,
            assertion: SleepAssertion(reason: "Open Caffeine keeping dimmed displays on"),
            schedule: scheduleOnMainRunLoop
        )
        brightness.onUnreachable = { [registrar] in registrar.repair() }
        observe(session: session, settings: settings)
    }

    /// Also when the switch is off: an earlier run may have died with the displays dark.
    func start() {
        brightness.restoreLeftovers()
        dimmer.refresh()
    }

    /// "Dim Now", for `DisplayOffAction`: dark until the next input. Unlike display
    /// sleep it doesn't lock the screen, and automation doesn't light it up when told
    /// to ignore it.
    var darkener: DisplaySleeping { DimNowDarkener(dimming: self) }

    fileprivate func dimNow() {
        registrar.sync(wanted: true)  // so the backlight goes down too, switch or not
        dimmer.dimNow()
    }

    func lidMoved(closed: Bool) {
        if !closed { dimmer.userIsBack() }
    }

    /// The lid is shut and nobody can see a screen, so there is nothing to dim, and
    /// the display assertion held for dimming would keep the built-in one lit.
    func setShutLid(_ isShut: Bool) {
        if isShut { dimmer.block(.shutLid) } else { dimmer.unblock(.shutLid) }
    }

    func appWillTerminate() {
        dimmer.appWillTerminate()
    }

    private func observe(session: CaffeineSession, settings: AppSettings) {
        // Both publish before the new value can be read, so look a moment later. On the
        // main queue, not the run loop, which would wait while a menu is open.
        session.$state.map(\.isActive).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [dimmer, deviceInput] isActive in
                // Nothing to dim without a session: no tap on every mouse move meanwhile.
                // It starts again when the dimming looks at the input next.
                if !isActive { deviceInput.stop() }
                dimmer.refresh()
            }
            .store(in: &observers)
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .map { settings.dimDisplaysWhenIdle ? settings.dimDelay.rawValue : 0 }
            .removeDuplicates()
            .sink { [dimmer] _ in dimmer.refresh() }
            .store(in: &observers)
        // Registered once dimming is used, and kept: macOS may leave an agent that was
        // unregistered and registered again disabled until the user allows it in Login
        // Items. It runs only while needed. Removing the app unregisters it.
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .map { settings.dimDisplaysWhenIdle }
            .prepend(settings.dimDisplaysWhenIdle)
            .removeDuplicates()
            .filter { $0 }
            .sink { [registrar] _ in registrar.sync(wanted: true) }
            .store(in: &observers)
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .map { settings.ignoreAutomationInput }
            .prepend(settings.ignoreAutomationInput)
            .removeDuplicates()
            .dropFirst()  // only ask when it is switched on
            .sink { [deviceInput, dimmer] isOn in
                if isOn { deviceInput.begin() } else { deviceInput.stop() }
                // Asked for the permission; the tap itself waits for a session.
                if !session.state.isActive { deviceInput.stop() }
                dimmer.refresh()
            }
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

private struct DimNowDarkener: DisplaySleeping {
    weak var dimming: DisplayDimming?
    func sleepDisplayNow() { MainActor.assumeIsolated { dimming?.dimNow() } }
    func wakeDisplays() {}
}
