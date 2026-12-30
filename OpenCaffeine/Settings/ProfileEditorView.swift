import SwiftUI

/// Edits one profile, or Default, as a copy: nothing changes until Save.
struct ProfileEditorView: View {
    /// Observed for the dots that show which conditions hold now.
    @ObservedObject var engine: ProfileEngine
    @ObservedObject var sync: SettingsSync
    let sources: SystemConditionSources
    let onDone: () -> Void

    private let original: Profile
    private var isDefault: Bool { original.id == ProfileIDs.defaultID }
    @State private var conflict = false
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
            original = Profile(id: ProfileIDs.defaultID, name: "Default", settings: settings)
        case .profile(let profile):
            original = profile
        }
        _profile = State(initialValue: original)
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsForm {
                if !isDefault {
                    Section {
                        TextField("Name", text: $profile.name)
                        if let nameProblem {
                            SettingsNotice(text: nameProblem) { EmptyView() }
                        }
                        SettingsToggle(
                            "Use when its conditions hold",
                            subtitle: "When off, it's used only when picked for a Mac.",
                            isOn: $profile.isEnabled
                        )
                    }
                }
                ProfileSettingsSection(settings: $profile.settings, preferences: engine.settings)
                if !isDefault { conditions }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onDone).keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(nameProblem != nil)
            }
            .padding(12)
        }
        .frame(width: 560, height: max(300, min(600, (NSScreen.main?.visibleFrame.height ?? 660) - 60)))
        .alert("This profile changed while you were editing", isPresented: $conflict) {
            Button("Save as Copy") {
                engine.saveCopy(of: profile)
                onDone()
            }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The original was updated or deleted. Save a copy to keep your edits without replacing it.")
        }
        .onChange(of: ConditionNeeds(conditions: profile.conditions), initial: true) { _, needs in
            engine.previewConditions(needs)
        }
        .onDisappear { engine.previewConditions([]) }
    }

    private var nameProblem: String? {
        guard !isDefault else { return nil }
        let trimmed = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Enter a profile name." }
        if trimmed.count > SyncProfiles.maxNameLength {
            return "Use at most \(SyncProfiles.maxNameLength) characters."
        }
        if !engine.canUseName(profile.name, for: profile.id), !engine.hasChanged(since: original) {
            return "Choose a unique name other than Default."
        }
        return nil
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
                    onDelete: { [id = condition.id] in profile.conditions.removeAll { $0.id == id } }
                )
            }
            Menu("Add Condition") {
                ForEach(ProfileRuleKind.allCases) { kind in
                    Button {
                        let rule = kind.newRule(device: engine.device, network: sources.currentNetwork())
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
        guard !engine.hasChanged(since: original) else {
            conflict = true
            return
        }
        guard nameProblem == nil else { return }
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
    @ObservedObject var preferences: AppSettings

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

#if DEBUG
#Preview("All conditions") {
    @Previewable @StateObject var data = SettingsSamples()
    ProfileEditorView(target: .profile(data.profile), engine: data.engine, sync: data.sync, sources: data.sources) {}
}
#Preview("Default profile") {
    @Previewable @StateObject var data = SettingsSamples(populated: false)
    ProfileEditorView(target: .defaults(data.settings.profileSettings), engine: data.engine,
                      sync: data.sync, sources: data.sources) {}
}
#endif
