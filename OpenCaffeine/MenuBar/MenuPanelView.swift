import SwiftUI

/// The menu panel: one Liquid Glass card, floated in a transparent window so it
/// refracts the desktop. Its height is the same in every state, because the window
/// doesn't resize while it is open. Pure view layer (excluded from coverage); state
/// lives in the injected session/settings/clock, wording in `MenuPanelText`.
struct MenuPanelView: View {
    @ObservedObject var session: CaffeineSession
    let starter: SessionStarter
    @ObservedObject var settings: AppSettings
    /// Ticks only while the panel is open (see `PanelClock`).
    let clock: PanelClock
    /// Which control the keyboard is on.
    @ObservedObject var focus: MenuPanelFocus
    @ObservedObject var lidSleep: LidSleepController
    /// MacBooks only: shows "Stay awake with lid closed".
    var hasLid = false
    var onScreensaver: () -> Void = {}
    /// Gets the selected duration, used to start a session if none is running.
    var onDisplayOff: (CaffeineDuration) -> Void = { _ in }
    /// Same, for "Dim Now".
    var onDimNow: (CaffeineDuration) -> Void = { _ in }
    var onLidModeChange: (Bool) -> Void = { _ in }
    var onApproveLidHelper: () -> Void = {}
    var onPreferences: () -> Void = {}
    var onAbout: () -> Void = {}
    var onCustom: () -> Void = {}
    var onQuit: () -> Void = {}
    var dismiss: () -> Void = {}

    @State private var selected: CaffeineDuration = .forever
    /// Makes VoiceOver follow the keyboard from control to control.
    @AccessibilityFocusState private var spokenControl: MenuPanelControl?

    private var active: Bool { session.state.isActive }

    var body: some View {
        VStack(spacing: Tokens.Panel.section) {
            hero
            durationSection
            VStack(spacing: Tokens.Panel.gap) {
                actionsRow
                switches
                footer
            }
        }
        .padding(Tokens.Panel.padding)
        .frame(width: Tokens.Panel.width)
        .modifier(PanelScrolling(focused: focus.current))
        .modifier(PanelCard())
        .onAppear { selected = settings.defaultDuration }
        .onChange(of: settings.defaultDuration) { _, duration in selected = duration }
        .onChange(of: focus.current) { _, control in spokenControl = control }
        .onReceive(focus.activations, perform: activate)
    }

    /// What a control does, whether it is clicked or used from the keyboard.
    private func activate(_ control: MenuPanelControl) {
        switch control {
        case .stayAwake: if active { session.stop() } else { start(selected) }
        case .duration(let duration): if active { start(duration) } else { selected = duration }
        case .extend: session.extend(by: TimeInterval(MenuPanelControl.extensionMinutes * 60))
        case .keepDisplayAwake: settings.keepDisplayAwake.toggle()
        case .dimDisplays: settings.dimDisplaysWhenIdle.toggle()
        case .lidMode: onLidModeChange(!settings.stayAwakeWithLidClosed)
        default:
            dismiss()
            activateAfterClosing(control)
        }
    }

    /// If it fails, the starter shows an alert; the panel would float above it.
    private func start(_ duration: CaffeineDuration) {
        if !starter.start(duration) { dismiss() }
    }

    private func activateAfterClosing(_ control: MenuPanelControl) {
        switch control {
        // These keep the panel open.
        case .stayAwake, .extend, .duration, .keepDisplayAwake, .dimDisplays, .lidMode: break
        case .customDuration: onCustom()
        case .screensaver: onScreensaver()
        case .displayOff: onDisplayOff(selected)
        case .dimNow: onDimNow(selected)
        case .approveLidHelper: onApproveLidHelper()
        case .settings: onPreferences()
        case .about: onAbout()
        case .quit: onQuit()
        }
    }

    private func focusTarget(
        _ control: MenuPanelControl, shape: some InsettableShape
    ) -> some ViewModifier {
        PanelFocusTarget(
            control: control, isFocused: focus.current == control, spokenControl: $spokenControl, shape: shape
        )
    }

    // MARK: Session

    private var hero: some View {
        VStack(spacing: 0) {
            Text("Open Caffeine").font(.macHeadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)

            CupButton(active: active) { activate(.stayAwake) }
                // The cup is an on/off control drawn as artwork: present it to
                // VoiceOver as a named switch instead of an unlabeled button.
                .accessibilityRepresentation {
                    Toggle("Stay awake", isOn: Binding(get: { active }, set: { _ in activate(.stayAwake) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                .modifier(focusTarget(.stayAwake, shape: Circle()))
                .frame(width: Tokens.Panel.ring, height: Tokens.Panel.ring)
                .background(SessionRing(state: session.state, clock: clock))

            SessionReadout(state: session.state, hideSeconds: settings.hideCountdownSeconds, clock: clock)
        }
    }

    // MARK: Durations

    private let chipColumns = Array(
        repeating: GridItem(.flexible(), spacing: Tokens.Panel.gap), count: MenuPanelControl.chipsPerRow
    )

    private var durationSection: some View {
        VStack(spacing: Tokens.Panel.gap) {
            HStack {
                Text("Keep awake for").font(.macHeadline)
                Spacer()
                if session.canExtend { extendButton }
            }
            .frame(height: 24)  // the button's height, shown or not
            LazyVGrid(columns: chipColumns, spacing: Tokens.Panel.gap) {
                ForEach(CaffeineDuration.standardPresets, id: \.self) { duration in
                    chip(duration.chipLabel, spoken: duration.displayName, .duration(duration),
                         selected: selection == .preset(duration))
                }
                chip("···", spoken: "Custom duration", .customDuration, selected: selection == .custom)
            }
        }
    }

    private var extendButton: some View {
        PanelTextButton(title: "+\(MenuPanelControl.extensionMinutes) min", look: .quiet) { activate(.extend) }
            .help("Makes this session \(MenuPanelControl.extensionMinutes) minutes longer.")
            .accessibilityLabel("Add \(MenuPanelControl.extensionMinutes) minutes")
            .modifier(focusTarget(.extend, shape: PanelTextButton.shape))
    }

    private func chip(
        _ label: String, spoken: String, _ control: MenuPanelControl, selected: Bool
    ) -> some View {
        Chip(label: label, spokenLabel: spoken, selected: selected, sessionActive: active) { activate(control) }
            .modifier(focusTarget(control, shape: Chip.shape))
    }

    private var selection: DurationSelection {
        .current(state: session.state, chosen: selected)
    }

    // MARK: Actions

    /// One-shot actions that blank the screen, side by side. All close the panel;
    /// the switches below are settings that last for the session.
    private var actionsRow: some View {
        HStack(spacing: Tokens.Panel.gap) {
            ActionTile(
                icon: "moon", title: "Screen Saver", spokenTitle: "Start Screen Saver",
                help: "Starts the screen saver."
            ) { activate(.screensaver) }
            .modifier(focusTarget(.screensaver, shape: ActionTile.shape))
            ActionTile(
                icon: "display", title: "Display Off", spokenTitle: "Turn Display Off",
                help: "Turns the display off now. Your Mac keeps running, and a session starts if none is."
            ) { activate(.displayOff) }
            .modifier(focusTarget(.displayOff, shape: ActionTile.shape))
            ActionTile(
                icon: "sun.min", title: "Dim Now", spokenTitle: "Dim Displays Now",
                help: "Darkens every display until you use your Mac. Doesn't lock it, apps keep working, "
                    + "and a session starts if none is."
            ) { activate(.dimNow) }
            .modifier(focusTarget(.dimNow, shape: ActionTile.shape))
        }
    }

    // MARK: Switches

    private var displayOverride: String? {
        settings.preventScreenSaver && !settings.keepDisplayAwake ? "Overridden by screen saver setting" : nil
    }

    /// Rows of equal height. To add one: a `PanelSwitchRow` here, and its control in
    /// `MenuPanelControl.rows` and `activate`.
    private var switches: some View {
        VStack(spacing: 0) {
            PanelSwitchRow(
                title: "Keep display awake",
                hint: displayOverride,
                isOn: Binding(get: { settings.keepDisplayAwake }, set: { settings.keepDisplayAwake = $0 }),
                focus: focusTarget(.keepDisplayAwake, shape: Capsule())
            ) {
                if let displayOverride { Text(displayOverride).foregroundStyle(.secondary) }
            }
            PanelSwitchRow(
                title: "Dim displays when idle",
                isOn: Binding(get: { settings.dimDisplaysWhenIdle }, set: { settings.dimDisplaysWhenIdle = $0 }),
                focus: focusTarget(.dimDisplays, shape: Capsule())
            )
            if hasLid {
                PanelSwitchRow(
                    title: "Stay awake with lid closed",
                    hint: lidSleep.state.caption,
                    isOn: Binding(get: { settings.stayAwakeWithLidClosed }, set: { onLidModeChange($0) }),
                    focus: focusTarget(.lidMode, shape: Capsule())
                ) { lidNote }
            }
        }
    }

    /// Only there when something needs the user's attention: approval, or a safety
    /// rule letting the Mac sleep.
    @ViewBuilder private var lidNote: some View {
        if let note = MenuPanelText.lidNote(for: lidSleep.state) {
            if lidSleep.state == .needsApproval {
                // Underlined rather than link blue, which is hard to read on some wallpapers.
                Button { activate(.approveLidHelper) } label: { Text(note).underline() }
                    .buttonStyle(.plain)
                    .help(lidSleep.state.caption ?? "")
                    .modifier(focusTarget(.approveLidHelper, shape: RoundedRectangle(cornerRadius: 4)))
            } else {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .help(lidSleep.state.caption ?? "")
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 4) {
            footerButton("Settings…", .settings)
            footerButton("About", .about)
            Spacer()
            footerButton("Quit", .quit)
        }
        // The text lines up with the rest; the pointer highlight reaches past it.
        .padding(.horizontal, -10)
        .padding(.bottom, -6)
    }

    private func footerButton(_ title: String, _ control: MenuPanelControl) -> some View {
        PanelTextButton(title: title) { activate(control) }
            .modifier(focusTarget(control, shape: PanelTextButton.shape))
    }
}

// Only the ring and readout depend on the one-second clock.
private struct SessionRing: View {
    let state: SessionState
    @ObservedObject var clock: PanelClock

    var body: some View {
        ProgressRing(progress: state.progressShown(now: clock.now), size: Tokens.Panel.ring, lineWidth: 5)
    }
}

private struct SessionReadout: View {
    let state: SessionState
    let hideSeconds: Bool
    @ObservedObject var clock: PanelClock

    var body: some View {
        Text(MenuPanelText.headline(for: state, now: clock.now, hideSeconds: hideSeconds))
            .font(.macCountdown(28))
            .frame(height: 36)
            .padding(.top, 4)

        Text(MenuPanelText.detail(for: state, now: clock.now))
            .font(.macBody)
            .foregroundStyle(Color.panelSecondary)
    }
}

#if DEBUG
@MainActor
private final class PanelSamples: ObservableObject {
    let session: CaffeineSession
    let settings: AppSettings
    let lid: LidSleepController
    let focus: MenuPanelFocus
    let clock: PanelClock
    let hasLid: Bool
    private let suite = "Canvas." + UUID().uuidString

    init(_ duration: CaffeineDuration?, hasLid: Bool) {
        self.hasLid = hasLid
        let hardware = SampleHardware()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        clock = PanelClock(currentDate: { now })
        session = CaffeineSession(assertion: hardware, clock: { now }, elapsedClock: { 0 }, schedule: { _, _ in })
        guard let store = UserDefaults(suiteName: suite) else { preconditionFailure("Canvas defaults") }
        settings = AppSettings(defaults: store)
        settings.defaultDuration = duration ?? .minutes(15)
        settings.showCountdown = true
        lid = LidSleepController(
            conditions: {
                LidSleepConditions(enabled: false, sessionActive: false, helperApproved: true,
                                   power: PowerStatus(onBattery: false, batteryPercent: 85), thermal: .nominal)
            },
            helperIsApproved: { true }, helper: hardware, system: hardware,
            closedLidShouldSleep: { false }, sleepDisabledNow: { false }
        )
        focus = MenuPanelFocus {
            MenuPanelControl.rows(canExtend: duration?.timeInterval != nil, hasLid: hasLid, needsLidApproval: false)
        }
        if let duration { try? session.start(duration, elapsed: duration.timeInterval.map { $0 * 0.4 } ?? 0) }
    }

    deinit { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
}

private final class SampleHardware: SleepAssertionProviding, SleepDisabling, SystemSleeping, UserAlerting {
    var isActive = false
    func acquire() { isActive = true }
    func release() { isActive = false }
    func setSleepDisabled(_ disabled: Bool, completion: @escaping (Bool) -> Void) { completion(true) }
    func recover(reregister: Bool) {}
    func sleepNow() {}
    func showAlert(title: String, message: String) {}
}

struct PanelCanvas: View {
    @StateObject private var data: PanelSamples

    init(_ duration: CaffeineDuration? = nil, hasLid: Bool = true) {
        _data = StateObject(wrappedValue: PanelSamples(duration, hasLid: hasLid))
    }

    var body: some View {
        MenuPanelView(
            session: data.session, starter: SessionStarter(session: data.session, alert: SampleHardware()),
            settings: data.settings, clock: data.clock, focus: data.focus, lidSleep: data.lid, hasLid: data.hasLid,
            onLidModeChange: { data.settings.stayAwakeWithLidClosed = $0 }
        )
        .padding()
    }
}

#Preview("Idle · MacBook") { PanelCanvas() }
#Preview("Countdown") { PanelCanvas(.minutes(45)) }
#Preview("Forever · Desktop") { PanelCanvas(.forever, hasLid: false).preferredColorScheme(.dark) }
#endif
