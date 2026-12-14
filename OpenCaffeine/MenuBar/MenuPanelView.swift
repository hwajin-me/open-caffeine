import SwiftUI

/// Design variant A — the modern Liquid Glass menu-bar popover, floated in a
/// transparent panel so the `.glassEffect` card refracts the desktop. Pure view
/// layer (excluded from coverage); state lives in the injected session/settings/clock.
struct MenuPanelView: View {
    @ObservedObject var session: CaffeineSession
    let starter: SessionStarter
    @ObservedObject var settings: AppSettings
    /// Ticks only while the panel is open (see `PanelClock`).
    @ObservedObject var clock: PanelClock
    /// Which control the keyboard is on.
    @ObservedObject var focus: MenuPanelFocus
    @ObservedObject var lidSleep: LidSleepController
    /// MacBooks only: shows "Stay awake with lid closed".
    var hasLid = false
    var onScreensaver: () -> Void = {}
    /// Gets the selected duration, used to start a session if none is running.
    var onDisplayOff: (CaffeineDuration) -> Void = { _ in }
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
    private var remaining: TimeInterval? { session.state.remaining(now: clock.now) }
    private var isForever: Bool {
        if case .active(let duration, _) = session.state { return duration.timeInterval == nil }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            hero
            durationSection
            actionsRow
            keepDisplayAwakeRow
            lidRow
            footer
        }
        .padding(16)
        .frame(width: 320)
        .toggleStyle(.switch)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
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
        case .stayAwake, .extend, .duration, .keepDisplayAwake, .lidMode: break  // these keep the panel open
        case .customDuration: onCustom()
        case .screensaver: onScreensaver()
        case .displayOff: onDisplayOff(selected)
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

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image("AppGlyph")
                .resizable().frame(width: 26, height: 26)
                .accessibilityHidden(true)  // decorative: the name is right next to it
            Text("Open Caffeine").font(.system(size: 15, weight: .semibold))
            Spacer()
            StatusPill(active: active)
        }
        .padding(.bottom, 14)
    }

    // MARK: Hero activate

    private var hero: some View {
        VStack(spacing: 4) {
            Button { activate(.stayAwake) } label: {
                ZStack {
                    ProgressRing(progress: session.state.progressShown(now: clock.now), size: 120, lineWidth: 6)
                    CupBadge(active: active)
                }
            }
            .buttonStyle(.plain)
            // The cup is an on/off control drawn as artwork: present it to
            // VoiceOver as a named switch instead of an unlabeled button.
            .accessibilityRepresentation {
                Toggle("Stay awake", isOn: Binding(get: { active }, set: { _ in activate(.stayAwake) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            // Outside the progress ring, whose line reaches past the button's edge.
            .modifier(focusTarget(.stayAwake, shape: Circle().inset(by: -4)))

            Text(active ? countdownText : "Asleep")
                .font(.macCountdown(26))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                // An overlay, so the panel keeps its height and the countdown its place.
                .overlay(alignment: .trailing) {
                    if session.canExtend {
                        ExtendButton { activate(.extend) }
                            .modifier(focusTarget(.extend, shape: Capsule()))
                    }
                }
                .padding(.top, 6)
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 14)
    }

    private var countdownText: String {
        CountdownFormatter.string(remaining: remaining, hideSeconds: settings.hideCountdownSeconds)
    }

    private var subtitle: String {
        guard active else { return "Click the cup to stay awake" }
        return isForever ? "Awake — no time limit" : "remaining · Mac stays awake"
    }

    // MARK: Durations

    private let chipColumns = Array(
        repeating: GridItem(.flexible(), spacing: 6), count: MenuPanelControl.chipsPerRow
    )

    private var durationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("KEEP AWAKE FOR")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: chipColumns, spacing: 6) {
                ForEach(CaffeineDuration.standardPresets, id: \.self) { duration in
                    Chip(
                        label: duration.chipLabel,
                        spokenLabel: duration.displayName,
                        selected: selection == .preset(duration)
                    ) { activate(.duration(duration)) }
                    .modifier(focusTarget(.duration(duration), shape: Chip.shape))
                }
                Chip(
                    label: "···",
                    spokenLabel: "Custom duration",
                    selected: selection == .custom
                ) { activate(.customDuration) }
                .modifier(focusTarget(.customDuration, shape: Chip.shape))
            }
        }
        .padding(.top, 4)
    }

    private var selection: DurationSelection {
        .current(state: session.state, chosen: selected)
    }

    // MARK: Actions + footer

    /// One-shot actions that blank the screen, side by side. Both close the panel;
    /// the switches below are settings that last for the session.
    private var actionsRow: some View {
        HStack(spacing: 6) {
            ActionTile(
                icon: "moon", title: "Screensaver", spokenTitle: "Start Screensaver",
                help: "Starts the screen saver."
            ) { activate(.screensaver) }
            .modifier(focusTarget(.screensaver, shape: ActionTile.shape))
            ActionTile(
                icon: "display", title: "Display Off", spokenTitle: "Turn Display Off",
                help: "Turns the display off now. Your Mac keeps running."
            ) { activate(.displayOff) }
            .modifier(focusTarget(.displayOff, shape: ActionTile.shape))
        }
        .padding(.top, 12)
    }

    private var keepDisplayAwakeRow: some View {
        HStack {
            Text("Keep display awake").font(.system(size: 12.5)).foregroundStyle(.secondary)
                .accessibilityHidden(true)  // the switch speaks this title itself
            Spacer()
            MacSwitch("Keep display awake", isOn: Binding(
                get: { settings.keepDisplayAwake },
                set: { settings.keepDisplayAwake = $0 }
            ))
            .modifier(focusTarget(.keepDisplayAwake, shape: Capsule()))
        }
        .padding(.top, 8)
    }

    /// Keep working with the lid closed. The caption only appears when something
    /// needs the user's attention: approval, or a safety rule letting the Mac sleep.
    @ViewBuilder private var lidRow: some View {
        if hasLid {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Stay awake with lid closed").font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)  // the switch speaks this title itself
                    Spacer()
                    MacSwitch("Stay awake with lid closed", isOn: Binding(
                        get: { settings.stayAwakeWithLidClosed },
                        set: { onLidModeChange($0) }
                    ))
                    .modifier(focusTarget(.lidMode, shape: Capsule()))
                }
                lidCaption
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var lidCaption: some View {
        if let caption = lidSleep.state.caption {
            if lidSleep.state == .needsApproval {
                Button { activate(.approveLidHelper) } label: {
                    Text(caption).font(.system(size: 11)).foregroundStyle(Color.accentColor)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .modifier(focusTarget(.approveLidHelper, shape: RoundedRectangle(cornerRadius: 4)))
            } else {
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(lidSleep.state.captionIsWarning ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 4) {
                FootButton(icon: "gearshape", title: "Settings") { activate(.settings) }
                    .modifier(focusTarget(.settings, shape: FootButton.shape))
                FootButton(icon: "info.circle", title: "About") { activate(.about) }
                    .modifier(focusTarget(.about, shape: FootButton.shape))
                Spacer()
                FootButton(icon: "power", title: "Quit") { activate(.quit) }
                    .modifier(focusTarget(.quit, shape: FootButton.shape))
            }
            .padding(.top, 10)
        }
        .padding(.top, 12)
    }
}
