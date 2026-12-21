import ServiceManagement
import SwiftUI

struct DurationSettingsView: View {
    @ObservedObject var settings: AppSettings
    /// The user turned the brightness guard off in System Settings.
    @State private var guardIsOff = false
    /// "Ignore automation" can't see keys yet.
    @State private var needsInputMonitoring = false
    /// Looked up once: asking IOKit on every body evaluation made dragging the
    /// slider do needless work, and a Mac doesn't gain or lose its battery.
    var hasBattery = Self.macHasBattery

    private static let macHasBattery = SystemBatteryProvider().currentBattery().hasBattery

    var body: some View {
        SettingsForm {
            Section("Session") {
                Picker(selection: $settings.defaultDuration) {
                    ForEach(CaffeineDuration.choices(including: settings.defaultDuration), id: \.self) { duration in
                        Text(duration.displayName).tag(duration)
                    }
                } label: {
                    SettingsLabel("Default duration", subtitle: "For the hot key, at launch and in the menu.")
                }
                if LidMonitor.hasLid {
                    SettingsToggle(
                        "Stay awake while logged out",
                        subtitle: "With \u{201C}Stay awake with lid closed\u{201D} on in the menu, "
                            + "also without a session "
                            + "while nobody is logged in: at the login window, after a restart and during "
                            + "macOS setup. Not below \(SleepBlockSafety.minimumBatteryPercent)% battery or when hot.",
                        isOn: $settings.stayAwakeLoggedOut
                    )
                    .disabled(!settings.stayAwakeWithLidClosed)
                }
            }

            Section("Display") {
                SettingsToggle(
                    "Keep display awake",
                    subtitle: "When off, the display can sleep while your Mac stays awake.",
                    isOn: $settings.keepDisplayAwake
                )
                if LidMonitor.hasLid {
                    SettingsToggle(
                        "Don't lock with the lid closed",
                        subtitle: "With \u{201C}Stay awake with lid closed\u{201D} on in the menu, "
                            + "the display goes dark "
                            + "instead of off, so your Mac stays unlocked. Anyone who opens it can use it.",
                        isOn: $settings.keepUnlockedWithLidClosed
                    )
                    .disabled(!settings.stayAwakeWithLidClosed)
                }
                SettingsToggle(
                    "Dim displays when idle",
                    subtitle: "Darkens every display during a session until you use your Mac.",
                    isOn: $settings.dimDisplaysWhenIdle
                )
                Picker(selection: $settings.dimDelay) {
                    ForEach(DimDelay.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    SettingsLabel(
                        "Dim after",
                        subtitle: "Monitors your Mac can't dim turn black but stay backlit."
                    )
                }
                .disabled(!settings.dimDisplaysWhenIdle)
                if guardIsOff {  // only once dimming was used: Dim Now needs it too
                    SettingsNotice(text: "Allow Open Caffeine in Login Items to dim the backlight too.") {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                SettingsToggle(
                    "Ignore automation tools",
                    subtitle: "Only your own mouse, trackpad and keyboard count as use, so displays "
                        + "dim and stay dark while apps or scripts control your Mac.",
                    isOn: $settings.ignoreAutomationInput
                )
                if settings.ignoreAutomationInput, needsInputMonitoring {
                    SettingsNotice(
                        text: "Allow Open Caffeine in Input Monitoring to tell your keys from automation. "
                            + "If it is allowed already, quit and reopen Open Caffeine."
                    ) {
                        Button("Open Input Monitoring…") { NSWorkspace.shared.open(Self.inputMonitoringSettings) }
                    }
                }
            }

            Section("Battery") {
                BatteryThresholdRow(settings: settings, hasBattery: hasBattery)
            }
        }
        .task(id: settings.ignoreAutomationInput) {
            try? await Task.sleep(for: .milliseconds(300))  // the switch asks for the permission
            checkInputMonitoring()
        }
        .task(id: settings.dimDisplaysWhenIdle) {
            try? await Task.sleep(for: .milliseconds(300))  // the switch registers the guard
            checkGuard()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkGuard()  // perhaps back from System Settings
            checkInputMonitoring()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            // Only Settings: asking launchd on every menu panel or alert would be wasted.
            guard (note.object as? NSWindow)?.title == "Settings" else { return }
            checkGuard()  // Dim Now from the menu may have registered the guard meanwhile
        }
    }

    private static let inputMonitoringSettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    )!

    private func checkInputMonitoring() {
        needsInputMonitoring = !CGPreflightListenEventAccess()
    }

    private func checkGuard() {
        switch BrightnessAgentRegistration().status {
        case .enabled: guardIsOff = false
        case .disabledByUser: guardIsOff = true
        // Registering failed: only once dimming is in use, before that it is never asked for.
        case .notRegistered: guardIsOff = settings.dimDisplaysWhenIdle
        }
    }
}

private struct BatteryThresholdRow: View {
    @ObservedObject var settings: AppSettings
    let hasBattery: Bool

    private let title = "End session when battery is below"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(title) { Text(valueLabel).monospacedDigit() }
                .accessibilityHidden(true)  // the slider speaks both
            Slider(value: percentBinding, in: 0...50, step: 5)
                .labelsHidden()
                .disabled(!hasBattery)
                .accessibilityLabel(title)
                .accessibilityValue(valueLabel)
            Text(hasBattery
                 ? "Only on battery power. If you allow notifications, one tells you when it happens."
                 : "This Mac doesn't have a battery.")
                .font(.macSubheadline)
                .foregroundStyle(.secondary)
        }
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
