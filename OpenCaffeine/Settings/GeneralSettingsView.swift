import KeyboardShortcuts
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var settings: AppSettings
    let loginItem: LoginItemManager
    let onDockVisibilityChange: (Bool) -> Void
    var maintenance = MaintenanceActions()
    @ObservedObject var sync: SettingsSync = .shared
    @State private var loginItemNotice: LoginItemNotice?
    @State private var helperState: LidHelperState?

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent {
                    KeyboardShortcuts.Recorder(for: .toggleCaffeine).accessibilityLabel("Hot key")
                } label: {
                    SettingsLabel("Hot key", subtitle: "Starts or stops a session from any app.")
                }
                SettingsToggle("Show icon in Dock", isOn: showInDockBinding)
            }

            Section("Startup") {
                SettingsToggle("Start at login", isOn: startAtLoginBinding)
                if let loginItemNotice { notice(loginItemNotice) }
                SettingsToggle(
                    "Start a session when Open Caffeine opens",
                    subtitle: "Uses your default duration.",
                    isOn: $settings.startSessionAtLaunch
                )
                SettingsToggle("Show a welcome message when it opens", isOn: $settings.showInstructionMessage)
            }

            Section("iCloud") {
                SettingsToggle(
                    "Sync settings with iCloud",
                    subtitle: "Keeps your Macs alike, profiles included. Settings already in iCloud replace "
                        + "the ones on this Mac.",
                    isOn: $settings.syncWithICloud
                )
                if let text = sync.status.text() {
                    SettingsNotice(text: text, isProblem: sync.status.isProblem)
                }
            }

            Section("Maintenance") {
                if let reinstall = maintenance.reinstallHelper {
                    LabeledContent {
                        Button("Reinstall Helper") {
                            reinstall()
                            refreshHelperState()
                        }
                    } label: {
                        SettingsLabel(
                            "Lid helper",
                            subtitle: (helperState?.text ?? "") + " Reinstall it if lid mode stopped working, "
                                + "or after moving the app."
                        )
                    }
                }
                LabeledContent {
                    Button("Remove Open Caffeine…", role: .destructive, action: maintenance.removeApp)
                } label: {
                    SettingsLabel(
                        "Remove from this Mac",
                        subtitle: "Also removes settings, the lid helper and the login item. "
                            + "Dragging the app to the Trash leaves those behind."
                    )
                }
            }
        }
        .onAppear {
            loginItemNotice = actions.loginItemNotice()
            refreshHelperState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItemNotice = actions.loginItemNotice()
            refreshHelperState()
        }
        // Registering runs off the main queue and may retry for half a minute, and approval
        // happens in System Settings: look again now and then while this is shown.
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in refreshHelperState() }
    }

    private func refreshHelperState() {
        helperState = maintenance.helperState()
    }

    private func notice(_ notice: LoginItemNotice) -> some View {
        SettingsNotice(text: notice.text) {
            if notice == .needsApproval {
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
    }

    private var actions: GeneralSettingsActions {
        GeneralSettingsActions(
            settings: settings,
            loginItem: loginItem,
            onDockVisibilityChange: onDockVisibilityChange
        )
    }

    private var startAtLoginBinding: Binding<Bool> {
        Binding(get: { settings.startAtLogin }, set: { loginItemNotice = actions.setStartAtLogin($0) })
    }

    private var showInDockBinding: Binding<Bool> {
        Binding(get: { settings.showIconInDock }, set: { actions.setShowInDock($0) })
    }
}
