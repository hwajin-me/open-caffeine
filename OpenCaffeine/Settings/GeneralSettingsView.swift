import KeyboardShortcuts
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var settings: AppSettings
    let loginItem: LoginItemManager
    let onDockVisibilityChange: (Bool) -> Void
    let isVisible: Bool
    @ObservedObject var sync: SettingsSync
    var sampleShortcut: String?
    @State private var loginItemNotice: LoginItemNotice?

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent {
                    if let sampleShortcut { Text(sampleShortcut) } else { recorder }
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
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard isVisible else { return }
            loginItemNotice = actions.loginItemNotice()
        }
        .onChange(of: isVisible, initial: true) { _, visible in
            if visible { loginItemNotice = actions.loginItemNotice() }
        }
    }

    private var recorder: some View {
        KeyboardShortcuts.Recorder(for: .toggleCaffeine).accessibilityLabel("Hot key")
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

/// Keep repair and removal reachable even at the minimum window height.
struct MaintenanceSettingsView: View {
    let maintenance: MaintenanceActions
    let isVisible: Bool
    @State private var helperState: LidHelperState?

    var body: some View {
        SettingsForm {
            if let reinstall = maintenance.reinstallHelper {
                Section {
                    LabeledContent {
                        if helperState == .needsApproval {
                            Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                        } else {
                            Button(helperState == .installing ? "Installing…" : "Reinstall Helper") {
                                reinstall()
                                refreshHelperState()
                            }
                            .disabled(helperState == .installing)
                        }
                    } label: {
                        SettingsLabel("Status", subtitle: helperState?.text ?? "Checking…")
                    }
                } header: {
                    Text("Lid helper")
                } footer: {
                    Text("Reinstall the helper if lid mode stops working or you move the app.")
                }
            }
            Section {
                LabeledContent {
                    Button("Remove Open Caffeine…", role: .destructive, action: maintenance.removeApp)
                        .disabled(helperState == .installing)
                } label: {
                    SettingsLabel("Remove from this Mac", subtitle: "Ends your session and moves the app to the Trash.")
                }
            } header: {
                Text("Uninstall")
            } footer: {
                Text("Removes local settings, the login item, the lid helper and the brightness guard. "
                    + "Settings in iCloud stay available to your other Macs.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isVisible { refreshHelperState() }
        }
        .task(id: isVisible) {
            guard isVisible, maintenance.reinstallHelper != nil else { return }
            while !Task.isCancelled {
                refreshHelperState()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    private func refreshHelperState() {
        let latest = maintenance.helperState()
        if helperState != latest { helperState = latest }
    }
}

#if DEBUG
#Preview("General") { SettingsCanvas(.general) }
#Preview("Helper failed") { SettingsCanvas(.maintenance, populated: false) }
#Preview("Helper installed") { SettingsCanvas(.maintenance) }
#endif
