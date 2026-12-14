import SwiftUI

/// The "Updates" preferences tab (design 4), wired to Sparkle via
/// `UpdaterService`: a status block with a real Check Now button, an
/// automatic-check toggle, and the update channel. View shell — excluded from
/// the coverage gate.
struct UpdatesSettingsView<Updater: SoftwareUpdating>: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var updater: Updater

    var body: some View {
        SettingsPage {
            SettingsGroup { statusRow }
                .padding(.top, 18)  // this group has no label to set it off

            SettingsGroupLabel(text: "Automatic Updates")
            SettingsGroup {
                SettingsRow(
                    "Automatically check for updates",
                    subtitle: "Open Caffeine checks once a day in the background.",
                    first: true,
                    isOn: autoCheckBinding
                )
            }

            SettingsGroupLabel(text: "Update Channel")
            SettingsGroup {
                SettingsRow(
                    "Receive updates from",
                    subtitle: "Beta builds may be less stable.",
                    first: true
                ) {
                    Picker("Receive updates from", selection: channelBinding) {
                        ForEach(UpdateChannel.allCases) { channel in
                            Text(channel.displayName).tag(channel)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 14) {
            Image("AppGlyph")
                .resizable().frame(width: 52, height: 52)
                .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                .accessibilityHidden(true)  // decorative
            VStack(alignment: .leading, spacing: 2) {
                // Says what is installed. Whether that is the latest version is only
                // known after a check, and Sparkle's own window reports it.
                Text("Open Caffeine \(version)").font(.macTitle3)
                Text(UpdateStatusFormatter.lastChecked(updater.lastUpdateCheckDate))
                    .font(.macCallout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Check Now") { updater.checkForUpdates() }
                .buttonStyle(.borderedProminent)
                .disabled(!updater.canCheckForUpdates)
        }
        .padding(14)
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
