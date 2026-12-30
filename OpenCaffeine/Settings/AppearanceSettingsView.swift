import SwiftUI

/// How Open Caffeine looks: light or dark, its menu bar icon, and the countdown.
/// View shell — excluded from the coverage gate.
struct AppearanceSettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsForm {
            Section {
                Picker("Appearance", selection: $settings.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                MenuBarIconPicker(selection: $settings.iconStyle)
            } header: {
                Text("Menu Bar Icon")
                Text("Left: idle. Right: while your Mac is being kept awake.")
            }

            Section("Countdown") {
                SettingsToggle("Show next to the menu bar icon", isOn: $settings.showCountdown)
                // Stays enabled without the menu bar countdown: the menu's own countdown uses it too.
                SettingsToggle("Hide seconds", isOn: $settings.hideCountdownSeconds)
            }
        }
    }
}

#if DEBUG
#Preview("Appearance") { SettingsCanvas(.appearance) }
#endif
