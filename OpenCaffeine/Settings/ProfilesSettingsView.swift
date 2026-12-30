import SwiftUI

/// The Profiles tab: which profile this Mac uses, and the list of profiles.
/// View shell; the rules are in `ProfileEngine` and `ProfileMatcher`.
struct ProfilesSettingsView: View {
    @ObservedObject var engine: ProfileEngine
    @ObservedObject var sync: SettingsSync
    let sources: SystemConditionSources

    @State private var editing: Editing?
    @State private var naming = false
    @State private var newName = ""
    @State private var deleting: Profile?

    var body: some View {
        SettingsForm {
            Section {
                Picker(selection: selection) {
                    Text("Automatic").tag(ProfileSelection.automatic)
                    Divider()
                    Text("Default").tag(ProfileSelection.fixed(ProfileIDs.defaultID))
                    ForEach(engine.library.profiles) { Text($0.name).tag(ProfileSelection.fixed($0.id)) }
                } label: {
                    SettingsLabel(
                        "Profile for this Mac",
                        subtitle: "Automatic uses the first profile whose conditions hold."
                    )
                }
                LabeledContent {
                    Text(engine.library.name(of: engine.active) ?? "Default").fontWeight(.medium)
                } label: {
                    SettingsLabel("In use now", subtitle: inUseReason)
                }
            }

            Section {
                ProfileListRow(
                    name: "Default", summary: "When no other profile is used",
                    isActive: engine.active == ProfileIDs.defaultID
                ) {
                    Button("Edit…") { editing = .defaults(engine.library.defaultSettings) }
                }
                ForEach(Array(engine.library.profiles.enumerated()), id: \.element.id) { index, profile in
                    ProfileListRow(
                        name: profile.name,
                        summary: ProfileText.summary(of: profile, macName: macName),
                        isActive: engine.active == profile.id
                    ) {
                        Button("Edit…") { editing = .profile(profile) }
                        Button("Duplicate") {
                            engine.createProfile(named: engine.copyName(of: profile), copying: profile.id)
                        }
                        Divider()
                        Button("Move Up") { engine.move(profile.id, by: -1) }.disabled(index == 0)
                        Button("Move Down") { engine.move(profile.id, by: 1) }
                            .disabled(index == engine.library.profiles.count - 1)
                        Divider()
                        Button("Delete…", role: .destructive) { deleting = profile }
                    }
                }
                Button("New Profile…") {
                    newName = ""
                    naming = true
                }
            } header: {
                Text("Profiles")
            } footer: {
                Text(footer).font(.macSubheadline).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $editing) { target in
            ProfileEditorView(
                target: target, engine: engine, sync: sync, sources: sources, onDone: { editing = nil }
            )
        }
        .alert("New Profile", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create") {
                if let id = engine.createProfile(named: newName),
                   let profile = engine.library.profiles.first(where: { $0.id == id }) {
                    editing = .profile(profile)
                }
            }
            .disabled(!engine.canUseName(newName)
                || newName.trimmingCharacters(in: .whitespacesAndNewlines).count > SyncProfiles.maxNameLength)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose a unique name up to \(SyncProfiles.maxNameLength) characters. "
                + "The profile starts with your current settings.")
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleting.map { engine.delete($0.id) } }
        } message: {
            Text(sync.status == .off ? "This can't be undone." : "It's also deleted on your other Macs.")
        }
    }

    private var selection: Binding<ProfileSelection> {
        Binding(get: { engine.selection }, set: { engine.select($0) })
    }

    private var inUseReason: String {
        if case .fixed = engine.selection { return "Picked for this Mac." }
        guard let profile = engine.library.profiles.first(where: { $0.id == engine.active }) else {
            return engine.library.profiles.isEmpty ? "No other profiles yet." : "No profile's conditions hold."
        }
        return ProfileText.summary(of: profile, macName: macName) + "."
    }

    private var footer: String {
        var text = "Profiles are tried from the top. Each sets the default duration, the display, dimming "
            + "and lid settings; changing those in the menu changes the profile in use."
        if sync.status != .off {
            text += " Profiles sync with your other Macs; this Mac's name shows there."
        }
        return text
    }

    private func macName(_ id: String) -> String {
        if id == engine.device { return "this Mac" }
        return sync.devices.first { $0.id == id }?.name ?? "another Mac"
    }

}

/// What the editor sheet edits.
enum Editing: Identifiable {
    case defaults(ProfileSettings)
    case profile(Profile)

    var id: String {
        switch self {
        case .defaults: return ProfileIDs.defaultID
        case .profile(let profile): return profile.id
        }
    }
}

private struct ProfileListRow<Actions: View>: View {
    let name: String
    let summary: String
    let isActive: Bool
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
                .accessibilityLabel(isActive ? "In use" : "Not in use")
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(2)
                Text(summary).font(.macSubheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            .help(name + " — " + summary)
            Spacer()
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(name == "Default" ? "Edit Default" : "Edit, duplicate, move or delete \(name)")
            .accessibilityLabel("Actions for \(name)")
        }
    }
}

#if DEBUG
#Preview("Profiles") { SettingsCanvas(.profiles) }
#Preview("No profiles") { SettingsCanvas(.profiles, populated: false) }
#endif
