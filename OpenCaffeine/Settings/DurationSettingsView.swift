import SwiftUI

struct DurationSettingsView: View {
    @ObservedObject var settings: AppSettings
    /// Looked up once: asking IOKit on every body evaluation made dragging the
    /// slider do needless work, and a Mac doesn't gain or lose its battery.
    var hasBattery = Self.macHasBattery

    private static let macHasBattery = SystemBatteryProvider().currentBattery().hasBattery

    var body: some View {
        SettingsPage {
            SettingsGroupLabel(text: "Session")
            SettingsGroup {
                SettingsRow(
                    "Default duration",
                    subtitle: "Used by the hot key, at launch and in the menu.",
                    first: true
                ) {
                    Picker("Default duration", selection: defaultDurationBinding) {
                        ForEach(CaffeineDuration.standardPresets, id: \.self) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(
                    "Keep the screen on",
                    subtitle: "When off, the display can sleep while your Mac stays awake.",
                    isOn: $settings.keepDisplayAwake
                )
                SettingsRow(
                    "Dim displays when idle",
                    subtitle: "Darkens all displays during a session until you use the mouse or keyboard.",
                    isOn: $settings.dimDisplaysWhenIdle
                )
                SettingsRow(
                    "Dim after",
                    subtitle: "Monitors whose brightness your Mac can't set turn black but stay backlit."
                ) {
                    Picker("Dim after", selection: $settings.dimDelay) {
                        ForEach(DimDelay.allCases, id: \.self) { delay in
                            Text(delay.label).tag(delay)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                .disabled(!settings.dimDisplaysWhenIdle)
            }

            SettingsGroupLabel(text: "Countdown")
            SettingsGroup {
                SettingsRow("Show countdown next to the menu bar icon", first: true, isOn: $settings.showCountdown)
                // Stays enabled without the menu bar countdown: the menu's own countdown uses it too.
                SettingsRow(
                    "Hide seconds in countdown",
                    subtitle: "Shows hours:minutes, both in the menu bar and in the menu.",
                    isOn: $settings.hideCountdownSeconds
                )
            }

            SettingsGroupLabel(text: "Battery")
            SettingsGroup {
                BatteryThresholdRow(settings: settings, hasBattery: hasBattery)
            }
        }
    }

    private var defaultDurationBinding: Binding<CaffeineDuration> {
        Binding(
            get: { settings.defaultDuration },
            set: { settings.defaultDuration = $0 }
        )
    }
}

private struct BatteryThresholdRow: View {
    @ObservedObject var settings: AppSettings
    let hasBattery: Bool

    private let title = "Allow sleep if battery gets below"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.macBody)
                Spacer()
                Text(valueLabel)
                    .font(.macHeadline)
                    .monospacedDigit()
                    .foregroundStyle(hasBattery && settings.sleepBelowBatteryPercent > 0 ? .primary : .secondary)
            }
            .accessibilityHidden(true)  // the slider speaks both
            Slider(value: percentBinding, in: 0...50, step: 5)
                .disabled(!hasBattery)
                .accessibilityLabel(title)
                .accessibilityValue(valueLabel)
            Text(hasBattery
                 ? """
                 On battery power, Open Caffeine ends the session so your Mac can sleep and protect its charge. \
                 If you allow notifications, one explains why.
                 """
                 : "This Mac doesn't have a battery.")
                .font(.macSubheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
    }

    private var valueLabel: String {
        BatteryThresholdFormatter.label(hasBattery: hasBattery, percent: settings.sleepBelowBatteryPercent)
    }

    private var percentBinding: Binding<Double> {
        Binding(
            get: { Double(settings.sleepBelowBatteryPercent) },
            set: { settings.sleepBelowBatteryPercent = Int($0) }
        )
    }
}
