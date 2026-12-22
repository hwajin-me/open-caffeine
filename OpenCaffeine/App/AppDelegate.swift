import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    // These refer to each other, so the compiler needs to be told one type.
    private lazy var assertion: SleepAssertion = SleepAssertion(  // swiftlint:disable:this redundant_type_annotation
        kind: { [unowned self] in
            // Nobody sees a display under a shut lid, so don't keep it on there.
            // Under a shut lid the display stays awake only to keep the Mac unlocked.
            SleepAssertionKind(keepDisplayAwake: shutLidDisplay.isAlone
                ? shutLidDisplay.mode == .keptUnlocked
                : settings.requiresAwakeDisplay)
        }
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
    private lazy var dimNow = DisplayOffAction(session: session, starter: starter, display: dimming.darkener)
    private let hasLid = LidMonitor.hasLid
    private lazy var lidHelper = LidSleepHelperClient()
    private lazy var lidSleep = LidSleepController(
        conditions: { [unowned self] in self.lidConditions() },
        helperIsApproved: { [unowned self] in self.lidHelper.isApproved },
        helper: lidHelper,
        system: PMSetSystemSleeper(),
        closedLidShouldSleep: { Clamshell.current()?.shouldSleep ?? false },
        sleepDisabledNow: { RootDomain.sleepDisabled }
    )
    private lazy var loggedOutAwake = LoggedOutAwakeController(
        wanted: { [settings] in settings.stayAwakeWithLidClosed && settings.stayAwakeLoggedOut },
        helperIsApproved: { [unowned self] in self.lidHelper.isApproved },
        mayBeSaved: { FileManager.default.fileExists(atPath: LidSleepHelper.loggedOutUsers.path) },
        send: { [unowned self] in self.lidHelper.setStaysAwakeLoggedOut($0, completion: $1) },
        schedule: scheduleOnMainRunLoop
    )
    /// "Don't lock with the lid closed" also keeps Screen Sharing from locking the Mac
    /// when the viewer leaves; only the helper can change that (`ScreenShareRelock`).
    private lazy var noRelock = LoggedOutAwakeController(
        wanted: { [settings] in settings.stayAwakeWithLidClosed && settings.keepUnlockedWithLidClosed },
        helperIsApproved: { [unowned self] in self.lidHelper.isApproved },
        mayBeSaved: { FileManager.default.fileExists(atPath: LidSleepHelper.noRelockUsers.path) },
        send: { [unowned self] in self.lidHelper.setNoRelockAfterScreenSharing($0, completion: $1) },
        schedule: scheduleOnMainRunLoop,
        name: "Screen-sharing relock"
    )
    private var lidMonitor: LidMonitor?
    private lazy var shutLidDisplay = ShutLidDisplay(
        conditions: { [unowned self] in
            ShutLidConditions(
                lidIsShut: Clamshell.isShut,
                externalDisplayInUse: LidMonitor.externalDisplayInUse(),
                keepsMacAwake: self.lidSleep.state.keepsMacAwake,
                isLit: LidMonitor.isAnyDisplayLit(),
                // Only for this user's own session: not while another user is at the Mac.
                staysUnlocked: self.settings.keepUnlockedWithLidClosed && self.isConsoleUser
            )
        },
        display: WakeReportingDisplay { [unowned self] in self.notificationWake.userIsBack() },
        clock: { ProcessInfo.processInfo.systemUptime },
        schedule: scheduleOnMainRunLoop,
        onChange: { [unowned self] mode in
            self.session.reapplyAssertionIfActive()
            self.dimming.setShutLid(mode)
        }
    )
    private lazy var notificationWake = NotificationWakeGuard(
        // Not while another user is at the Mac: the displays are theirs.
        session: { [unowned self] in
            self.session.state.isActive && self.isConsoleUser ? self.session.starts : nil
        },
        idleTime: { IdleTime.current() },
        displays: { PMSetDisplaySleeper.onlineDisplays() },
        display: PMSetDisplaySleeper(),
        clock: { ProcessInfo.processInfo.systemUptime }
    )
    private var wakeObservers: Set<AnyCancellable> = []
    /// Read at launch, not assumed: the app may start in a session switched away from.
    private var isConsoleUser = AppDelegate.sessionIsOnConsole()
    private let resumeStore = SessionResumeStore.live()
    /// Sparkle is quitting the app to replace it; see `updateWillRelaunch()`.
    private var isRelaunching = false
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
        onDockVisibilityChange: { [weak self] visible in self?.applyDockVisibility(visible) },
        maintenance: MaintenanceActions(
            removeApp: { [weak self] in self?.removeApp() },
            reinstallHelper: hasLid ? { [weak self] in self?.reinstallHelper() } : nil,
            helperState: { [weak self] in self.flatMap { $0.hasLid ? $0.lidHelper.state : nil } }
        )
    )
    private let trashedApp = TrashedApp()
    private lazy var trashWatch = BundleTrashWatch(
        locate: { [trashedApp] in trashedApp.currentPath() },
        schedule: { delay, work in scheduleOnMainRunLoop(after: delay) { MainActor.assumeIsolated { work() } } },
        canAsk: { NSApp.modalWindow == nil && RunLoop.current.currentMode != .eventTracking },
        launchFolderExists: { [trashedApp] in trashedApp.launchFolderExists },
        onTrashed: { [weak self] place in self?.appWasTrashed(place) }
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosting the unit tests: don't touch the menu bar, hot keys, updater,
        // login item, or the developer's real preferences.
        guard !AppLaunchLogic.isRunningAsTestHost(environment: ProcessInfo.processInfo.environment) else { return }
        // First: it puts in the settings of the profile in use, which the rest reads.
        ProfileEngine.shared.start()
        FocusFilterState.refresh()
        loginItem.sync(enabled: settings.startAtLogin)
        applyDockVisibility(settings.showIconInDock)
        installMenuBar()
        installHotKey()
        installSessionClock()
        installBatteryMonitor()
        installLidMode()
        installNotificationWakeGuard()
        dimming.start(displaysAsleep: PMSetDisplaySleeper.anyDisplayAsleep(), isConsoleUser: isConsoleUser)
        installUpdater()
        installSettingsSync()
        startLaunchSession()
        showInstructionMessageIfNeeded()
        if trashedApp.isWatchable { trashWatch.start() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if menuBar != nil, trashedApp.isWatchable { trashWatch.check() }
        recheckApproval()
        settingsSync?.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Also called when hosting the unit tests, which never started any of this.
        if menuBar != nil { dimming.appWillTerminate() }
        if hasLid { lidSleep.appWillTerminate() }
        if isRelaunching { resumeStore.save(session.resumable) }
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
        controller.onDimNow = { [weak self] duration in self?.dimNow.perform(startingWith: duration) }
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

    private func startLaunchSession() {
        let resumed = resumeStore.take()
        let wanted = resumed != nil || settings.startSessionAtLaunch
        switch AppLaunchLogic.launchSession(wanted: wanted, lowBattery: batteryMonitor?.lowBattery) {
        case .none: break
        case .start:
            let started = starter.start(resumed?.duration ?? settings.defaultDuration, elapsed: resumed?.elapsed ?? 0)
            let displaysAsleep = PMSetDisplaySleeper.anyDisplayAsleep()
            // A Mac left alone, or an app relaunched after a crash, may find the
            // displays asleep already: the assertion only stops them going to sleep.
            if AppLaunchLogic.wakesDisplays(
                started: started,
                keepsDisplayAwake: settings.requiresAwakeDisplay,
                displaysAsleep: displaysAsleep,
                // Read here: lid mode hasn't looked at the lid yet this early.
                nobodySees: Clamshell.current()?.closed == true && !LidMonitor.externalDisplayInUse(),
                idleSeconds: IdleTime.current().hardware
            ) {
                PMSetDisplaySleeper().wakeDisplays()
            } else if displaysAsleep {
                // Left asleep on purpose, say by an update installed while nobody was
                // there: a notification may light them only for a moment, as after any
                // other display sleep.
                notificationWake.displaysDidSleep()
            }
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
}

extension AppDelegate {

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
        loggedOutAwake.refresh()
        noRelock.refresh()
    }

    /// A notification lights sleeping displays only for a moment, unless the user is back.
    private func installNotificationWakeGuard() {
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in self?.notificationWake.displaysDidSleep() }
            .store(in: &wakeObservers)
        center.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in self?.notificationWake.displaysDidWake() }
            .store(in: &wakeObservers)
        center.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
            .sink { [weak self] _ in
                self?.isConsoleUser = false
                self?.notificationWake.userIsBack()
                self?.refreshShutLidDisplay()
            }
            .store(in: &wakeObservers)
        center.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.isConsoleUser = true
                self?.refreshShutLidDisplay()
            }
            .store(in: &wakeObservers)
    }

    /// Whether this login session owns the console. Unknown counts as not: the one
    /// thing it gates (`keptUnlocked`, the notification wake guard) fails safe that way.
    private static func sessionIsOnConsole() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session[kCGSessionOnConsoleKey as String] as? Bool ?? false
    }

    /// "Don't lock with the lid closed" holds only while this user is at the console.
    private func refreshShutLidDisplay() {
        guard hasLid else { return }
        shutLidDisplay.refresh()
    }

    private func installLidMode() {
        guard hasLid else { return }
        // The switch is on but the helper isn't registered (a failed re-registration,
        // or a reinstall): register it again rather than wait for the user to notice.
        if settings.stayAwakeWithLidClosed, lidHelper.isUnregistered {
            lidHelper.registerInBackground()
        }
        lidHelper.onInterrupted = { [weak self] in
            self?.lidSleep.helperInterrupted()
            self?.loggedOutAwake.helperLost()
            self?.noRelock.helperLost()
        }
        lidHelper.onInvalidated = { [weak self] in
            self?.lidSleep.helperInvalidated()
            self?.loggedOutAwake.helperLost()
            self?.noRelock.helperLost()
        }
        // The main queue, not `RunLoop.main`: that waits while a dialog is open (e.g.
        // Custom Duration), and a session that ends meanwhile must give sleep back now.
        session.$state.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshLidMode() }
            .store(in: &lidObservers)
        // Only these switches matter here; other settings would just re-read the battery.
        let switches = { [settings] in
            [settings.stayAwakeWithLidClosed, settings.stayAwakeLoggedOut, settings.keepUnlockedWithLidClosed]
        }
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .map { _ in switches() }
            .prepend(switches())
            .removeDuplicates()
            .sink { [weak self] _ in self?.refreshLidMode() }
            .store(in: &lidObservers)
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .map { [settings] _ in settings.keepUnlockedWithLidClosed }
            .prepend(settings.keepUnlockedWithLidClosed)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.shutLidDisplay.refresh() }
            .store(in: &lidObservers)
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshLidMode() }
            .store(in: &lidObservers)
        lidSleep.$state.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.approvalPoller.restart()
                self?.shutLidDisplay.refresh()
            }
            .store(in: &lidObservers)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification))
            .sink { [weak self] _ in self?.shutLidDisplay.displaysDidChange() }
            .store(in: &lidObservers)
        let monitor = LidMonitor { [weak self] closed in
            if !closed { self?.notificationWake.userIsBack() }
            self?.shutLidDisplay.refresh()
            self?.dimming.lidMoved(closed: closed)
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

    /// Registers first: after a reinstall the switch may be on without the helper being
    /// registered, and System Settings would have nothing to allow.
    private func openApprovalSettings() {
        if lidHelper.register() != .approved { lidHelper.openApprovalSettings() }
        approvalPoller.restart()
    }

    /// The user is looking: show the current state, even if polling gave up.
    private func recheckApproval() {
        // Not before launch has finished, nor when hosting the unit tests.
        guard hasLid, menuBar != nil else { return }
        approvalPoller.resume()
    }

    /// On the next run-loop turn, so launching finishes before the alert waits for an answer.
    private func showInstructionMessageIfNeeded() {
        guard settings.showInstructionMessage else { return }
        ModalAlerter().showAlert(title: "Open Caffeine is running in your menu bar", message: """
        Click its icon in the menu bar to keep your Mac awake.
        You can set a hot key in Settings to do the same with one press.
        """)
    }
}

// MARK: - Updates and removal

extension AppDelegate {
    private func installUpdater() {
        let updater = UpdaterService.shared
        updater.onWillRelaunch = { [weak self] in self?.updateWillRelaunch() }
        updater.mayInstallNow = {
            UpdateInstallPolicy(idle: IdleTime.current(), dialogIsOpen: NSApp.modalWindow != nil).mayInstall
        }
        updater.start(automaticallyChecks: settings.autoCheckUpdates)
    }

    /// A session goes on in the updated app. In between nobody holds sleep off: the
    /// helper puts sleep back as always and only waits longer before it sleeps a Mac
    /// whose lid is shut. So whatever goes wrong, the Mac can sleep.
    private func updateWillRelaunch() {
        isRelaunching = true
        lidHelper.expectRelaunch()
        // Quitting later, after an update that didn't go through, is a normal quit.
        scheduleOnMainRunLoop(after: 60) { [weak self] in
            MainActor.assumeIsolated { self?.isRelaunching = false }
        }
    }

    /// The app was dragged to the Trash while running. Deleting it that way would leave the
    /// root lid helper, the login item and the settings behind, so ask what was meant.
    private func appWasTrashed(_ place: BundlePlace) {
        guard !isRelaunching else { return }  // an update moves the old copy away
        let choice = TrashPrompt.ask(canPutBack: place == .inTrash)
        if choice == .removeCompletely { removeApp(askFirst: false) } else if choice == .putBack { putBack() }
    }

    private func putBack() {
        guard trashedApp.putBack() else { return }
        trashWatch.check()
        // The helper lets go of everything once it sees the app gone; tell it all again.
        if hasLid, settings.stayAwakeWithLidClosed { reinstallHelper() }
        loginItem.sync(enabled: settings.startAtLogin)
    }

    /// Settings › General: registers it anew from this copy; its settings are sent again.
    private func reinstallHelper() {
        lidHelper.recover(reregister: true)
        refreshLidMode()
    }

    /// "Remove Open Caffeine…" in Settings, or after the app was dragged to the Trash.
    private func removeApp(askFirst: Bool = true) {
        if askFirst { guard RemovalPrompt.confirm() else { return } }
        let actions = SystemRemoval()
        actions.beforeDeletingSettings = { [weak self] in self?.settingsSync?.detachForRemoval() }
        actions.endRunningSession = { [unowned self] in
            self.session.stop()
            self.refreshLidMode()
            self.dimming.appWillTerminate()
        }
        SystemRemoval.removeFromApp(actions, ownBundle: { [trashedApp] in trashedApp.inPlace() })
    }
}
