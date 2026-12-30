import ServiceManagement
import SwiftUI

struct DurationSettingsView: View {
    @ObservedObject var settings: AppSettings
    @Binding var tab: SettingsTab
    let isVisible: Bool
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
                LabeledContent {
                    Button("Open Profiles") { tab = .profiles }
                } label: {
                    SettingsLabel(
                        "Duration, display and lid",
                        subtitle: "Edit session duration, display dimming and lid behavior in each profile."
                    )
                }
                if LidMonitor.hasLid {
                    SettingsToggle(
                        "Stay awake while logged out",
                        subtitle: "Requires “Stay awake with lid closed”. Keeps your Mac awake at the login window "
                            + "and during setup, except below \(SleepBlockSafety.minimumBatteryPercent)% battery "
                            + "or when hot.",
                        isOn: $settings.stayAwakeLoggedOut
                    )
                    .disabled(!settings.stayAwakeWithLidClosed)
                }
            }

            Section("Display") {
                SettingsToggle(
                    "Prevent automatic screen saver",
                    subtitle: "During sessions, keep the display awake even when the profile allows sleep. "
                        + "Use Dim Now for a dark screen. Manual lock and closed-lid rules still apply.",
                    isOn: $settings.preventScreenSaver
                )
                if guardIsOff {  // only once dimming was used: Dim Now needs it too
                    SettingsNotice(text: "Allow Open Caffeine in Login Items to dim the backlight too.") {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                SettingsToggle(
                    "Dim together with Universal Control",
                    subtitle: "Enable on every Mac. Linked displays dim when all Macs are idle and wake when "
                        + "you use one. Allow Local Network access if asked.",
                    isOn: $settings.dimWithLinkedDevices
                )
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
        .task(id: isVisible ? settings.ignoreAutomationInput : nil) {
            guard isVisible else { return }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            checkInputMonitoring()
        }
        .task(id: isVisible ? settings.dimDisplaysWhenIdle : nil) {
            guard isVisible else { return }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            checkGuard()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard isVisible else { return }
            checkGuard()  // perhaps back from System Settings
            checkInputMonitoring()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            // Only Settings: asking launchd on every menu panel or alert would be wasted.
            guard isVisible, (note.object as? NSWindow)?.title == "Settings" else { return }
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

#if DEBUG
#Preview("Duration") { SettingsCanvas(.sessions) }
#Preview("Desktop") { SettingsCanvas(.sessions, populated: false) }
#endif
