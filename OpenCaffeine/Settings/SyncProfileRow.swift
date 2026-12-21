import SwiftUI

/// Picks the sync profile this Mac uses, and makes, renames and deletes profiles.
/// View shell; the rules are in `SettingsSync` and `SyncProfiles`.
struct SyncProfileRow: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var sync: SettingsSync
    @State private var naming: Naming?
    @State private var name = ""
    /// Kept while the dialog is open, in case another Mac deletes it meanwhile.
    @State private var deleting: SyncProfile?

    private enum Naming {
        case new
        case rename(SyncProfile)

        var title: String {
            switch self {
            case .new: return "New Profile"
            case .rename: return "Rename Profile"
            }
        }

        var action: String {
            switch self {
            case .new: return "Create"
            case .rename: return "Rename"
            }
        }
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                Picker("Profile", selection: selection) {
                    Text("Shared").tag(SyncProfiles.shared)
                    ForEach(sync.profiles) { Text($0.name).tag($0.id) }
                    // Its name may still be on its way from another Mac.
                    if current == nil, settings.syncProfile != SyncProfiles.shared {
                        Text("Profile from another Mac").tag(settings.syncProfile)
                    }
                }
                .labelsHidden()
                .fixedSize()
                actions
            }
        } label: {
            SettingsLabel("Profile for this Mac", subtitle: subtitle)
        }
        .alert(naming?.title ?? "", isPresented: isNaming) {
            TextField("Name", text: $name)
            Button(naming?.action ?? "OK", action: commitName)
                .disabled(!sync.canUseName(name, for: renamedID))
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .new? = naming {
                Text(
                    "Starts with this Mac's settings. For example “Desk” for a Mac that stays shut, "
                        + "“Travel” for one you carry."
                )
            }
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?", isPresented: isDeleting, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleting.map { sync.deleteProfile($0.id) } }
        } message: {
            Text("Every Mac that uses it goes back to Shared.")
        }
        .onChange(of: sync.profiles) {
            // Deleted on another Mac while the dialog was open.
            if let renamedID, !sync.profiles.contains(where: { $0.id == renamedID }) { naming = nil }
        }
    }

    private var actions: some View {
        Menu {
            Button("New Profile…") { startNaming(.new, name: "") }
            if let current {
                Button("Rename “\(current.name)”…") { startNaming(.rename(current), name: current.name) }
                Button("Delete “\(current.name)”…", role: .destructive) { deleting = current }
            }
            let others = sync.devices.filter { $0.id != sync.device }
            if !others.isEmpty {
                Divider()
                Menu("Forget a Mac") {
                    ForEach(others) { mac in
                        Button("\(mac.name) (\(profileName(mac.profile)))") { sync.forgetDevice(mac.id) }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Profile actions")
        .help("New, rename or delete a profile, or forget a Mac")
    }

    private var renamedID: String? {
        if case .rename(let profile)? = naming { return profile.id }
        return nil
    }

    /// The profile this Mac uses, if it isn't Shared and its name has arrived.
    private var current: SyncProfile? {
        sync.profiles.first { $0.id == settings.syncProfile }
    }

    private var subtitle: String {
        let what = "Duration, display, battery and dimming settings follow the profile."
        let others = sync.devices
            .filter { $0.profile == settings.syncProfile && $0.id != sync.device }
            .map(\.name)
        // The name goes into iCloud Drive as it is; say so once profiles are in use.
        let shown = sync.profiles.isEmpty ? what : what + " Your other Macs see this Mac's name."
        guard !others.isEmpty else { return shown }
        return shown + " Also on this profile: " + others.formatted(.list(type: .and)) + "."
    }

    private var selection: Binding<String> {
        Binding(get: { settings.syncProfile }, set: { sync.useProfile($0) })
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    /// Tells apart Macs that share a name.
    private func profileName(_ id: String) -> String {
        id == SyncProfiles.shared ? "Shared" : sync.profiles.first { $0.id == id }?.name ?? "deleted profile"
    }

    private var isNaming: Binding<Bool> {
        Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })
    }

    private func startNaming(_ mode: Naming, name: String) {
        self.name = name
        naming = mode
    }

    private func commitName() {
        switch naming {
        case .new: sync.createProfile(named: name)
        case .rename(let profile): sync.renameProfile(profile.id, to: name)
        case nil: break
        }
        naming = nil
    }
}
