import SwiftUI

/// The "Updates" preferences tab (design 4), wired to Sparkle via
/// `UpdaterService`: a status block with a real Check Now button, an
/// automatic-check toggle, and the update channel. View shell — excluded from
/// the coverage gate.
struct UpdatesSettingsView<Updater: SoftwareUpdating>: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var updater: Updater
    var onRemoveApp: () -> Void = {}

    var body: some View {
        SettingsForm {
            Section { statusRow }
            Section {
                SettingsToggle("Check for updates automatically", subtitle: "Once a day.", isOn: autoCheckBinding)
                SettingsToggle(
                    "Install updates automatically",
                    subtitle: "Downloads them and installs them while you're away. A running session goes on.",
                    isOn: $updater.automaticallyInstallsUpdates
                )
                .disabled(!settings.autoCheckUpdates)
                Picker(selection: channelBinding) {
                    ForEach(UpdateChannel.allCases) { Text($0.displayName).tag($0) }
                } label: {
                    SettingsLabel("Update channel", subtitle: "Beta versions may be less stable.")
                }
            }

            Section("Uninstall") {
                LabeledContent {
                    Button("Remove Open Caffeine…", role: .destructive, action: onRemoveApp)
                } label: {
                    SettingsLabel(
                        "Remove from this Mac",
                        subtitle: "Also removes settings, the lid helper and the login item."
                    )
                }
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 12) {
            Image("AppGlyph")
                .resizable().frame(width: 52, height: 52)
                .accessibilityHidden(true)  // decorative
            VStack(alignment: .leading, spacing: 2) {
                // Says what is installed. Whether that is the latest version is only
                // known after a check, and Sparkle's own window reports it.
                Text("Open Caffeine \(version)").font(.macTitle3)
                Text(UpdateStatusFormatter.status(
                    readyVersion: updater.readyVersion, lastCheck: updater.lastUpdateCheckDate
                )).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if updater.readyVersion != nil {
                Button("Install and Reopen") { updater.installReadyUpdate() }
                    .controlSize(.regular)
            } else {
                Button("Check Now") { updater.checkForUpdates() }
                    .controlSize(.regular)
                    .disabled(!updater.canCheckForUpdates)
            }
        }
    }

    private var autoCheckBinding: Binding<Bool> {
        Binding(
            get: { settings.autoCheckUpdates },
            set: {
                settings.autoCheckUpdates = $0
                updater.automaticallyChecksForUpdates = $0
            }
        )
    }

    private var channelBinding: Binding<UpdateChannel> {
        Binding(
            get: { settings.updateChannel },
            set: {
                settings.updateChannel = $0
                updater.updateChannelDidChange()
            }
        )
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
