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
    private let link = UniversalControlLink()
    private let linkedUse: LinkedUseMonitor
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
        linkedUse = Self.linkedUse(over: link, settings: settings, deviceInput: deviceInput)
        dimmer = DisplayDimmer(
            conditions: {
                DimConditions(
                    enabled: settings.dimDisplaysWhenIdle,
                    sessionActive: session.state.isActive,
                    delay: TimeInterval(settings.dimDelayInSeconds)
                )
            },
            idleTime: { [deviceInput] in
                // With a working tap the counters (72 reads, about 8 µs) aren't needed at all.
                guard settings.ignoreAutomationInput,
                      let deviceIdle = deviceInput.deviceIdleTime(counters: IdleTime.current())
                else { return IdleTime.current() }
                return deviceIdle
            },
            clock: { ProcessInfo.processInfo.systemUptime },
            cover: BlackScreenCover(),
            brightness: brightness,
            assertion: SleepAssertion(reason: "Open Caffeine keeping dimmed displays on"),
            schedule: scheduleOnMainRunLoop,
            linkedUse: { [linkedUse] in linkedUse.look(delay: $0) }
        )
        brightness.onUnreachable = { [registrar] in registrar.repair() }
        // No tap on every mouse move while nothing is dimmed or counted down; it starts
        // again when the dimming next looks at the input.
        dimmer.onStoppedWatching = { [deviceInput] in deviceInput.stop() }
        observe(session: session, settings: settings)
        observeLink(settings: settings)
    }

    /// Also when the switch is off: an earlier run may have died with the displays dark.
    /// Notifications only tell of changes: the app may start with the displays asleep or
    /// in a session switched away from, and then must not darken anything.
    func start(displaysAsleep: Bool, isConsoleUser: Bool) {
        brightness.restoreLeftovers()
        if displaysAsleep { dimmer.block(.displaysAsleep) }
        if !isConsoleUser { dimmer.block(.otherUser) }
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

    /// The lid is shut and nobody can see a screen. When the display is turned off
    /// there is nothing to dim, and the display assertion held for dimming would keep
    /// the built-in one lit. When it is kept on (so the Mac doesn't lock), it goes dark
    /// as with Dim Now, until the lid opens or someone uses the Mac.
    func setShutLid(_ mode: ShutLidMode) {
        // As for Dim Now: the backlight goes down only with the guard there to bring it back.
        if mode == .keptUnlocked { registrar.sync(wanted: true) }
        dimmer.shutLidChanged(to: mode)
    }

    /// Removal may stop before the app exits. Keep the links and observers reusable.
    func setRemoving(_ active: Bool, wantsGuard: Bool = false) {
        if active {
            dimmer.block(.removal)
        } else {
            if wantsGuard { registrar.sync(wanted: true) }
            dimmer.unblock(.removal)
        }
    }

    func appWillTerminate() {
        observers.removeAll()
        linkedUse.reset()
        link.close()
        deviceInput.stop()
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
            .map { settings.dimDisplaysWhenIdle ? settings.dimDelayInSeconds : 0 }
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
                dimmer.refresh()  // stops the tap again if nothing is to be dimmed yet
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

    private func observeLink(settings: AppSettings) {
        link.receiver = linkedUse
        linkedUse.onUse = { [weak dimmer] in dimmer?.linkedDeviceUsed() }
        dimmer.onDimmedWhenIdle = { [linkedUse] in linkedUse.watchPeers() }
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .map { settings.dimWithLinkedDevices }
            .prepend(settings.dimWithLinkedDevices)
            .removeDuplicates()
            .sink { [link, linkedUse, dimmer] isOn in
                if isOn {
                    link.open()
                } else {
                    link.close()
                    linkedUse.reset()
                }
                dimmer.refresh()
            }
            .store(in: &observers)
    }

    private static func linkedUse(
        over link: UniversalControlLink, settings: AppSettings, deviceInput: DeviceInputMonitor
    ) -> LinkedUseMonitor {
        LinkedUseMonitor(
            isEnabled: { settings.dimWithLinkedDevices },
            ownIdle: {
                // A linked Mac asking mustn't start the tap here: nothing would stop it.
                guard settings.ignoreAutomationInput, deviceInput.isWatching,
                      let deviceIdle = deviceInput.deviceIdleTime(counters: IdleTime.current())
                else { return IdleTime.hardwareIdle() }
                return deviceIdle.hardware
            },
            clock: { ProcessInfo.processInfo.systemUptime },
            link: link,
            schedule: scheduleOnMainRunLoop
        )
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
