import AppKit
import Combine
import SwiftUI

@MainActor
final class MenuBarController: NSObject {
    private let session: CaffeineSession
    private let starter: SessionStarter
    private let settings: AppSettings
    private let lidSleep: LidSleepController
    private let hasLid: Bool
    private let statusItem: NSStatusItem
    private var panel: MenuPanelController!
    private var cancellables: Set<AnyCancellable> = []
    private var refreshTimer: Timer?
    private var lastKeepDisplayAwake = false
    private var lastShowCountdown = false
    private var lastHideCountdownSeconds = false
    private var shownIcon: MenuBarIcon?
    private var shownAppearance: AppearanceMode?

    var onPreferences: (() -> Void)?
    var onAbout: (() -> Void)?
    var onStartScreensaver: (() -> Void)?
    var onDisplayOff: ((CaffeineDuration) -> Void)?
    var onLidModeChange: ((Bool) -> Void)?
    var onApproveLidHelper: (() -> Void)?
    var onCustomDurationRequested: (() -> Void)?
    var onPanelOpen: (() -> Void)?

    init(
        session: CaffeineSession,
        starter: SessionStarter,
        settings: AppSettings,
        lidSleep: LidSleepController,
        hasLid: Bool
    ) {
        self.session = session
        self.starter = starter
        self.settings = settings
        self.lidSleep = lidSleep
        self.hasLid = hasLid
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configurePanel()
        configureButton()
        observeSession()
        observeSettings()
        observeClockChanges()
        applyAppearance()
    }

    private func configurePanel() {
        let clock = PanelClock()
        let focus = MenuPanelFocus(rows: { [session, lidSleep, hasLid] in
            MenuPanelControl.rows(
                canExtend: session.canExtend,
                hasLid: hasLid,
                needsLidApproval: lidSleep.state == .needsApproval
            )
        })
        let root = MenuPanelView(
            session: session,
            starter: starter,
            settings: settings,
            clock: clock,
            focus: focus,
            lidSleep: lidSleep,
            hasLid: hasLid,
            onScreensaver: { [weak self] in self?.onStartScreensaver?() },
            onDisplayOff: { [weak self] duration in self?.onDisplayOff?(duration) },
            onLidModeChange: { [weak self] isOn in self?.onLidModeChange?(isOn) },
            onApproveLidHelper: { [weak self] in self?.onApproveLidHelper?() },
            onPreferences: { [weak self] in self?.onPreferences?() },
            onAbout: { [weak self] in self?.onAbout?() },
            onCustom: { [weak self] in self?.onCustomDurationRequested?() },
            onQuit: { NSApp.terminate(nil) },
            dismiss: { [weak self] in self?.panel.close() }
        )
        panel = MenuPanelController(
            rootView: root,
            focus: focus,
            onOpen: { [weak self] in
                clock.start()
                self?.onPanelOpen?()
            },
            onClose: clock.stop
        )
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.action = #selector(togglePanel)
        button.target = self
        button.setAccessibilityLabel(MenuBarIconModel.accessibilityLabel)
        // Equal-width digits, so the menu bar doesn't shift as the countdown ticks.
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    }

    /// Swaps the image only when it would look different: this also runs for every
    /// preference write and must stay cheap.
    private func updateMenuBarImage(for state: SessionState) {
        let icon = MenuBarIconModel.icon(style: settings.iconStyle, state: state)
        guard icon != shownIcon, let button = statusItem.button else { return }
        shownIcon = icon
        button.image = MenuBarGlyphRenderer.image(icon)
        button.setAccessibilityValue(MenuBarIconModel.accessibilityValue(isActive: icon.isAwake))
    }

    func closePanel() {
        panel.close()
    }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        panel.toggle(below: button)
    }

    private func observeSession() {
        // Not `receive(on: RunLoop.main)`: that waits while a menu or slider is being
        // tracked, and the icon must change at once. `$state` emits before
        // `session.state` is set, so everything here uses the value it delivers.
        session.$state
            .sink { [weak self] state in
                self?.updateMenuBarImage(for: state)
                self?.refreshTitle(for: state)
                self?.scheduleTickIfNeeded(for: state)
            }
            .store(in: &cancellables)
    }

    private func observeSettings() {
        lastKeepDisplayAwake = settings.keepDisplayAwake
        lastShowCountdown = settings.showCountdown
        lastHideCountdownSeconds = settings.hideCountdownSeconds
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshTitle(for: self.session.state)
                self.updateMenuBarImage(for: self.session.state)
                self.applyAppearance()
                self.reapplyAssertionIfDisplayPreferenceChanged()
                self.rescheduleTickIfCountdownPreferenceChanged()
            }
            .store(in: &cancellables)
    }

    /// After sleep or a clock change the countdown text is out of date and its timer
    /// no longer fires when the text changes, so start it afresh.
    private func observeClockChanges() {
        ClockChanges.publisher()
            .sink { [weak self] in
                guard let self else { return }
                self.refreshTitle(for: self.session.state)
                self.scheduleTickIfNeeded(for: self.session.state)
            }
            .store(in: &cancellables)
    }

    private func reapplyAssertionIfDisplayPreferenceChanged() {
        guard settings.keepDisplayAwake != lastKeepDisplayAwake else { return }
        lastKeepDisplayAwake = settings.keepDisplayAwake
        session.reapplyAssertionIfActive()
    }

    /// Turning the countdown on mid-session must start the refresh timer (it used
    /// to show one title and freeze), and hiding seconds changes its cadence. Only
    /// reschedule on these changes: unrelated writes (e.g. dragging the battery
    /// slider) would otherwise keep restarting the timer before it fires.
    private func rescheduleTickIfCountdownPreferenceChanged() {
        guard settings.showCountdown != lastShowCountdown
            || settings.hideCountdownSeconds != lastHideCountdownSeconds else { return }
        lastShowCountdown = settings.showCountdown
        lastHideCountdownSeconds = settings.hideCountdownSeconds
        scheduleTickIfNeeded(for: session.state)
    }

    private func applyAppearance() {
        guard settings.appearanceMode != shownAppearance else { return }
        shownAppearance = settings.appearanceMode
        NSApp.appearance = settings.appearanceMode.nsAppearance
    }

    private func scheduleTickIfNeeded(for state: SessionState) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard let schedule = MenuBarIconModel.refreshSchedule(
            isActive: state.isActive,
            showCountdown: settings.showCountdown,
            hideSeconds: settings.hideCountdownSeconds,
            remaining: state.remaining()
        ) else { return }
        // A repeating timer keeps its phase (no drift), so with seconds hidden every
        // fire stays just past the moment the countdown text changes.
        let timer = Timer(
            fire: Date().addingTimeInterval(schedule.delay),
            interval: schedule.interval,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshTitle(for: self.session.state)
            }
        }
        timer.tolerance = schedule.tolerance
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func refreshTitle(for state: SessionState) {
        guard let button = statusItem.button else { return }
        let title = MenuBarIconModel.title(
            isActive: state.isActive,
            showCountdown: settings.showCountdown,
            hideSeconds: settings.hideCountdownSeconds,
            remaining: state.remaining()
        )
        if button.title != title { button.title = title }
    }
}
