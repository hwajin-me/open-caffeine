import SwiftUI

/// Edits one profile, or Default, as a copy: nothing changes until Save.
struct ProfileEditorView: View {
    /// Observed for the dots that show which conditions hold now.
    @ObservedObject var engine: ProfileEngine
    @ObservedObject var sync: SettingsSync
    let sources: SystemConditionSources
    let onDone: () -> Void

    private let isDefault: Bool
    @State private var profile: Profile

    init(
        target: Editing, engine: ProfileEngine, sync: SettingsSync, sources: SystemConditionSources,
        onDone: @escaping () -> Void
    ) {
        self.engine = engine
        self.sync = sync
        self.sources = sources
        self.onDone = onDone
        switch target {
        case .defaults(let settings):
            isDefault = true
            _profile = State(initialValue: Profile(id: ProfileIDs.defaultID, name: "Default", settings: settings))
        case .profile(let profile):
            isDefault = false
            _profile = State(initialValue: profile)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsForm {
                if !isDefault {
                    Section {
                        TextField("Name", text: $profile.name)
                        SettingsToggle(
                            "Use when its conditions hold",
                            subtitle: "When off, it's used only when picked for a Mac.",
                            isOn: $profile.isEnabled
                        )
                    }
                }
                ProfileSettingsSection(settings: $profile.settings)
                if !isDefault { conditions }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onDone).keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isDefault && !engine.canUseName(profile.name, for: profile.id))
            }
            .padding(12)
        }
        .frame(width: 560, height: 600)
    }

    @ViewBuilder private var conditions: some View {
        Section {
            if profile.conditions.count > 1 {
                Picker("Use it when", selection: $profile.match) {
                    Text("All conditions hold").tag(ProfileMatch.all)
                    Text("Any condition holds").tag(ProfileMatch.any)
                }
            }
            ForEach($profile.conditions) { $condition in
                ConditionEditor(
                    condition: $condition,
                    holdsNow: ProfileMatcher.holds(condition, for: profile.id, context: engine.context),
                    profile: profile.id,
                    thisMac: engine.device,
                    otherMacs: sync.devices.filter { $0.id != engine.device },
                    sources: sources,
                    onDelete: { profile.conditions.removeAll { $0.id == condition.id } }
                )
            }
            Menu("Add Condition") {
                ForEach(ProfileRuleKind.allCases) { kind in
                    Button {
                        let rule = kind.newRule(device: engine.device, network: SystemConditionSources.currentNetwork())
                        profile.conditions.append(ProfileCondition(rule: rule))
                    } label: {
                        Label(kind.title, systemImage: kind.systemImage)
                    }
                }
            }
            .fixedSize()
        } header: {
            Text("Conditions")
        } footer: {
            Text("A profile with no conditions is used only when picked for a Mac. A green dot "
                + "shows a condition that holds now; conditions are checked every "
                + "\(Int(ProfileEngine.interval)) seconds.")
                .font(.macSubheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func save() {
        if isDefault {
            engine.updateDefault(profile.settings)
        } else {
            engine.update(profile)
        }
        onDone()
    }
}

/// The settings a profile changes.
struct ProfileSettingsSection: View {
    @Binding var settings: ProfileSettings
    @ObservedObject private var preferences = AppSettings.shared

    var body: some View {
        Section("Settings") {
            Picker(selection: duration) {
                ForEach(CaffeineDuration.choices(including: duration.wrappedValue), id: \.self) {
                    Text($0.displayName).tag($0)
                }
            } label: {
                SettingsLabel("Default duration", subtitle: "For the hot key, at launch and in the menu.")
            }
            SettingsToggle(
                "Keep display awake",
                subtitle: preferences.preventScreenSaver
                    ? "Screen saver prevention overrides this switch on this Mac. Closed-lid rules still apply."
                    : "When off, the display can sleep while your Mac stays awake.",
                isOn: $settings.keepDisplayAwake
            )
            SettingsToggle(
                "Dim displays when idle",
                subtitle: "Darkens every display during a session until you use your Mac.",
                isOn: $settings.dimDisplaysWhenIdle
            )
            LabeledContent {
                HStack(spacing: 6) {
                    TextField("Seconds", value: delay, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 56)
                        .accessibilityLabel("Dim after, in seconds")
                    Stepper("Seconds", value: delay, in: ProfileSettings.dimDelayRange, step: 5)
                        .labelsHidden()
                    Menu("Presets") {
                        ForEach(ProfileText.dimDelayPresets, id: \.self) { seconds in
                            Button(ProfileText.delay(seconds)) { delay.wrappedValue = seconds }
                        }
                    }
                    .fixedSize()
                }
            } label: {
                SettingsLabel("Dim after", subtitle: ProfileText.delay(settings.dimDelaySeconds) + " without use.")
            }
            .disabled(!settings.dimDisplaysWhenIdle)
            if LidMonitor.hasLid {
                SettingsToggle(
                    "Stay awake with lid closed",
                    subtitle: "Turn it on once in the menu first, to allow the helper it needs.",
                    isOn: $settings.stayAwakeWithLidClosed
                )
                SettingsToggle(
                    "Don't lock with the lid closed",
                    subtitle: "With the lid closed and no monitor in use, the display goes dark instead of off, "
                        + "so your Mac stays unlocked. Leaving Screen Sharing doesn't lock it either. "
                        + "Anyone who opens it can use it.",
                    isOn: $settings.keepUnlockedWithLidClosed
                )
                .disabled(!settings.stayAwakeWithLidClosed)
            }
        }
    }

    private var delay: Binding<Int> {
        Binding(
            get: { settings.dimDelaySeconds },
            set: { settings.dimDelaySeconds = ProfileSettings.clampedDelay($0) }
        )
    }

    private var duration: Binding<CaffeineDuration> {
        Binding(
            get: { CaffeineDuration(seconds: settings.defaultDurationSeconds) },
            set: { settings.defaultDurationSeconds = $0.timeInterval.map { Int($0) } ?? -1 }
        )
    }
}
