import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    private lazy var assertion = SleepAssertion(
        kind: { [settings] in SleepAssertionKind(keepDisplayAwake: settings.keepDisplayAwake) }
    )
    private(set) lazy var session = CaffeineSession(assertion: assertion)
    private lazy var starter = SessionStarter(session: session, alert: ModalAlerter())
    private lazy var lowBattery = LowBatteryHandler(
        session: session,
        notifier: SystemNotifier(),
        alert: ModalAlerter()
    )
    private lazy var displayOff = DisplayOffAction(
        session: session,
        starter: starter,
        display: PMSetDisplaySleeper()
    )
    private let hasLid = LidMonitor.hasLid
    private lazy var lidHelper = LidSleepHelperClient()
    private lazy var lidSleep = LidSleepController(
        conditions: { [unowned self] in self.lidConditions() },
        helperIsApproved: { [unowned self] in self.lidHelper.isApproved },
        helper: lidHelper,
        display: PMSetDisplaySleeper(),
        system: PMSetSystemSleeper(),
        closedLidShouldSleep: { Clamshell.current()?.shouldSleep ?? false },
        sleepDisabledNow: { RootDomain.sleepDisabled }
    )
    private var lidMonitor: LidMonitor?
    private lazy var approvalPoller = ApprovalPoller(
        isWaiting: { [unowned self] in self.lidSleep.state.needsRechecking },
        recheck: { [unowned self] in self.refreshLidMode() },
        schedule: { delay, work in
            let timer = Timer(timeInterval: delay, repeats: false) { _ in work() }
            timer.tolerance = delay / 3
            RunLoop.main.add(timer, forMode: .common)
        }
    )
    private var lidObservers: Set<AnyCancellable> = []
    private var sessionObservers: Set<AnyCancellable> = []
    private let loginItem = LoginItemManager()
    private var menuBar: MenuBarController?
    private var hotKey: HotKeyService?
    private var settingsSync: SettingsSync?
    private var batteryMonitor: BatteryMonitor?
    private lazy var dimming = DisplayDimming(session: session, settings: settings)
    private lazy var preferencesWindow = PreferencesWindowController(
        onDockVisibilityChange: { [weak self] visible in self?.applyDockVisibility(visible) }
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosting the unit tests: don't touch the menu bar, hot keys, updater,
        // login item, or the developer's real preferences.
        guard !AppLaunchLogic.isRunningAsTestHost(environment: ProcessInfo.processInfo.environment) else { return }
        loginItem.sync(enabled: settings.startAtLogin)
        applyDockVisibility(settings.showIconInDock)
        installMenuBar()
        installHotKey()
        installSessionClock()
        installBatteryMonitor()
        installLidMode()
        dimming.start()
        UpdaterService.shared.start(automaticallyChecks: settings.autoCheckUpdates)
        installSettingsSync()
        startLaunchSessionIfWanted()
        showInstructionMessageIfNeeded()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        recheckApproval()
        settingsSync?.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Also called when hosting the unit tests, which never started any of this.
        if menuBar != nil { dimming.appWillTerminate() }
        if hasLid { lidSleep.appWillTerminate() }
        session.stop()
        settingsSync?.appWillTerminate()
        // Lid mode needs nothing here: when this process's connection closes, the
        // helper puts sleep back (and sleeps a Mac whose lid is shut).
    }

    func applyDockVisibility(_ visible: Bool) {
        NSApp.setActivationPolicy(AppLaunchLogic.activationPolicy(forDockVisible: visible))
    }

    /// The one Settings window, for both the menu panel and Cmd-comma.
    func showPreferences() {
        preferencesWindow.show()
    }

    private func installMenuBar() {
        let controller = MenuBarController(
            session: session,
            starter: starter,
            settings: settings,
            lidSleep: lidSleep,
            hasLid: hasLid
        )
        controller.onPreferences = { [weak self] in self?.showPreferences() }
        controller.onAbout = { AboutPanel.show() }
        controller.onStartScreensaver = { ScreenSaverLauncher.launch() }
        controller.onDisplayOff = { [weak self] duration in self?.displayOff.perform(startingWith: duration) }
        controller.onLidModeChange = { [weak self] isOn in self?.setLidMode(isOn) }
        controller.onApproveLidHelper = { [weak self] in self?.openApprovalSettings() }
        controller.onCustomDurationRequested = { [weak self] in
            guard let self else { return }
            if let duration = CustomDurationPrompt.ask() {
                self.starter.start(duration)
            }
        }
        controller.onPanelOpen = { [weak self] in self?.recheckApproval() }
        menuBar = controller
    }

    private func installHotKey() {
        hotKey = HotKeyService(session: session, settings: settings, starter: starter)
    }

    private func startLaunchSessionIfWanted() {
        let wanted = settings.startSessionAtLaunch
        switch AppLaunchLogic.launchSession(wanted: wanted, lowBattery: batteryMonitor?.lowBattery) {
        case .none: break
        case .start: starter.start(settings.defaultDuration)
        case .batteryTooLow(let battery): lowBattery.launchSessionSkipped(battery)
        }
    }

    /// The session's expiry timer stands still while the Mac sleeps, and its
    /// countdown follows the clock.
    private func installSessionClock() {
        ClockChanges.publisher()
            .sink { [weak self] in self?.session.reevaluate() }
            .store(in: &sessionObservers)
    }

    private func installBatteryMonitor() {
        let monitor = BatteryMonitor(
            threshold: { [settings] in settings.sleepBelowBatteryPercent },
            limitCameFromAnotherMac: { [weak self] in
                self?.settingsSync?.cameFromAnotherMac("sleepBelowBatteryPercent") ?? false
            },
            onLow: { [weak self] battery in self?.lowBattery.batteryIsLow(battery) },
            onLimitSet: { [weak self] in self?.lowBattery.limitWasSet() },
            onChange: { [weak self] in self?.refreshLidMode() }
        )
        monitor.startObserving()
        monitor.observeThreshold(changes: settings.objectWillChange)
        batteryMonitor = monitor
        // `$state` emits before `session.state` is set, so check a moment later.
        session.$state.map(\.isActive)
            .removeDuplicates()
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.batteryMonitor?.sessionDidStart() }
            .store(in: &sessionObservers)
    }

    /// Does nothing but watch the switch in Settings until the user turns it on.
    private func installSettingsSync() {
        let sync = SettingsSync.shared
        sync.start()
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { _ in sync.refresh() }
            .store(in: &sessionObservers)
        settingsSync = sync
    }

    // MARK: Lid mode (MacBooks)

    private func lidConditions() -> LidSleepConditions {
        let enabled = hasLid && settings.stayAwakeWithLidClosed
        return LidSleepConditions(
            enabled: enabled,
            sessionActive: session.state.isActive,
            helperApproved: enabled && lidHelper.isApproved,
            power: SystemBatteryProvider().currentPowerStatus(),
            thermal: ProcessInfo.processInfo.thermalState
        )
    }

    private func refreshLidMode() {
        guard hasLid else { return }
        lidSleep.refresh()
    }

    private func installLidMode() {
        guard hasLid else { return }
        lidHelper.onInterrupted = { [weak self] in self?.lidSleep.helperInterrupted() }
        lidHelper.onInvalidated = { [weak self] in self?.lidSleep.helperInvalidated() }
        session.$state.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshLidMode() }
            .store(in: &lidObservers)
        // Only the lid switch matters here; other settings would just re-read the battery.
        settings.objectWillChange.receive(on: RunLoop.main)
            .map { [settings] _ in settings.stayAwakeWithLidClosed }
            .prepend(settings.stayAwakeWithLidClosed)
            .removeDuplicates()
            .sink { [weak self] _ in self?.refreshLidMode() }
            .store(in: &lidObservers)
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshLidMode() }
            .store(in: &lidObservers)
        lidSleep.$state.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.approvalPoller.restart() }
            .store(in: &lidObservers)
        let monitor = LidMonitor { [weak self] in
            self?.lidSleep.lidDidClose(externalDisplayCount: LidMonitor.externalDisplayCount())
        }
        monitor.start()
        lidMonitor = monitor
    }

    /// The user flipped the switch. The first time, explain and register the helper.
    private func setLidMode(_ isOn: Bool) {
        guard isOn else {
            settings.stayAwakeWithLidClosed = false
            return
        }
        if !lidHelper.isApproved {
            menuBar?.closePanel()
            guard LidModePrompt.confirm() else { return }
            switch lidHelper.register() {
            case .approved:
                break
            case .needsApproval:
                openApprovalSettings()
            case .failed:
                LidModePrompt.showUnavailable()
                return
            }
        }
        settings.stayAwakeWithLidClosed = true
    }

    private func openApprovalSettings() {
        lidHelper.openApprovalSettings()
        approvalPoller.restart()
    }

    /// The user is looking: show the current state, even if polling gave up.
    private func recheckApproval() {
        // Not before launch has finished, nor when hosting the unit tests.
        guard hasLid, menuBar != nil else { return }
        approvalPoller.resume()
    }

    private func showInstructionMessageIfNeeded() {
        guard settings.showInstructionMessage else { return }
        let alert = NSAlert()
        alert.messageText = "Open Caffeine is running in your menu bar"
        alert.informativeText = """
        Click its icon in the menu bar to keep your Mac awake.
        You can set a hot key in Settings to do the same with one press.
        """
        alert.addButton(withTitle: "OK")
        FrontPresenter.runModal(alert)
    }
}
