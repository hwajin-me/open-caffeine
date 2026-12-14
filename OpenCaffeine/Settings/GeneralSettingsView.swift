import KeyboardShortcuts
import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var settings: AppSettings
    let loginItem: LoginItemManager
    let onDockVisibilityChange: (Bool) -> Void
    @ObservedObject var sync: SettingsSync = .shared

    var body: some View {
        SettingsPage {
            SettingsGroupLabel(text: "Menu Bar")
            SettingsGroup {
                iconRow
                SettingsRow("Hot key", subtitle: "Starts or stops a session from any app.") {
                    KeyboardShortcuts.Recorder(for: .toggleCaffeine)
                        .accessibilityLabel("Hot key")
                }
            }

            SettingsGroupLabel(text: "Appearance")
            SettingsGroup {
                SettingsRow("Appearance", subtitle: "Auto follows your Mac's setting.", first: true) {
                    appearanceControl
                }
                SettingsRow("Show icon in Dock", isOn: showInDockBinding)
            }

            SettingsGroupLabel(text: "Startup")
            SettingsGroup {
                SettingsRow("Start at login", first: true, isOn: startAtLoginBinding)
                SettingsRow(
                    "Start a session when Open Caffeine opens",
                    subtitle: "Uses your default duration.",
                    isOn: $settings.startSessionAtLaunch
                )
                SettingsRow(
                    "Show instruction message when Open Caffeine opens",
                    isOn: $settings.showInstructionMessage
                )
            }

            SettingsGroupLabel(text: "Sync")
            SettingsGroup {
                SettingsRow(
                    "Sync settings with iCloud",
                    subtitle: """
                    Keeps the icon, hot key, appearance, session, countdown and battery settings the same on your \
                    Macs. When you turn this on, settings already in iCloud replace the ones on this Mac.
                    """,
                    first: true,
                    isOn: $settings.syncWithICloud
                )
                if let text = sync.status.text() { syncStatusRow(text) }
            }
        }
    }

    private var iconRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsRowText(
                title: "Menu bar icon",
                subtitle: "Left: idle. Right: while your Mac is being kept awake."
            )
            MenuBarIconPicker(selection: iconStyleBinding)
        }
        .padding(14)
    }

    private func syncStatusRow(_ text: String) -> some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, 14)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if sync.status.isProblem {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                }
                Text(text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.macSubheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .accessibilityElement(children: .combine)
    }

    private var appearanceControl: some View {
        MacSegmentedControl(selection: appearanceModeBinding, values: AppearanceMode.allCases) { mode, selected in
            HStack(spacing: 5) {
                if let icon = icon(for: mode) {
                    Image(systemName: icon).font(.system(size: 11)).accessibilityHidden(true)
                }
                Text(mode.displayName).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Appearance")
    }

    private func icon(for mode: AppearanceMode) -> String? {
        switch mode {
        case .auto: return nil
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    private var actions: GeneralSettingsActions {
        GeneralSettingsActions(
            settings: settings,
            loginItem: loginItem,
            onDockVisibilityChange: onDockVisibilityChange
        )
    }

    private var iconStyleBinding: Binding<MenuBarIconStyle> {
        Binding(get: { settings.iconStyle }, set: { actions.setIconStyle($0) })
    }

    private var appearanceModeBinding: Binding<AppearanceMode> {
        Binding(get: { settings.appearanceMode }, set: { settings.appearanceMode = $0 })
    }

    private var startAtLoginBinding: Binding<Bool> {
        Binding(get: { settings.startAtLogin }, set: { actions.setStartAtLogin($0) })
    }

    private var showInDockBinding: Binding<Bool> {
        Binding(get: { settings.showIconInDock }, set: { actions.setShowInDock($0) })
    }
}
