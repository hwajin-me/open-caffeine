import KeyboardShortcuts
import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var settings: AppSettings
    let loginItem: LoginItemManager
    let onDockVisibilityChange: (Bool) -> Void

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
