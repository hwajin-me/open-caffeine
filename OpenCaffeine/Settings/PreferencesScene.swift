import SwiftUI

/// The tabs of the Settings window, in sidebar order.
enum SettingsTab: CaseIterable, Identifiable {
    case general, appearance, profiles, sessions, updates, maintenance, feedback

    var id: Self { self }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .profiles: return "Profiles"
        case .sessions: return "Sessions & Battery"
        case .updates: return "Updates"
        case .maintenance: return "Maintenance"
        case .feedback: return "Feedback"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "circle.lefthalf.filled"
        case .profiles: return "person.crop.rectangle.stack"
        case .sessions: return "clock"
        case .updates: return "arrow.down.circle"
        case .maintenance: return "wrench.and.screwdriver"
        case .feedback: return "text.bubble"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .blue
        case .profiles: return .orange
        case .sessions: return .indigo
        case .updates: return .green
        case .maintenance: return .teal
        case .feedback: return .pink
        }
    }
}

/// The Settings window's content: picks the tab and owns what must outlive it.
struct PreferencesScene: View {
    @StateObject private var settings: AppSettings
    /// Owned here, not by the Feedback tab, so an unsent draft survives switching tabs.
    @StateObject private var feedback: FeedbackViewModel
    private let loginItem: LoginItemManager
    let onDockVisibilityChange: (Bool) -> Void
    let maintenance: MaintenanceActions
    @ObservedObject var visibility: SettingsVisibility

    @State private var tab: SettingsTab = .general

    init(onDockVisibilityChange: @escaping (Bool) -> Void, maintenance: MaintenanceActions,
         visibility: SettingsVisibility) {
        self.onDockVisibilityChange = onDockVisibilityChange
        self.maintenance = maintenance
        self.visibility = visibility
        loginItem = LoginItemManager()
        _settings = StateObject(wrappedValue: AppSettings.shared)
        _feedback = StateObject(wrappedValue: FeedbackViewModel(service: FeedbackService()))
    }

    #if DEBUG
    private var samples: SettingsSamples?

    init(samples: SettingsSamples) {
        self.samples = samples
        onDockVisibilityChange = { _ in }
        maintenance = MaintenanceActions()
        visibility = SettingsVisibility()
        loginItem = samples.login
        _settings = StateObject(wrappedValue: samples.settings)
        _feedback = StateObject(wrappedValue: samples.feedback)
    }
    #endif

    var body: some View {
        SettingsWindowLayout(tab: $tab) {
            #if DEBUG
            if let samples { samples.detail($tab) } else { liveDetail }
            #else
            liveDetail
            #endif
        }
    }

    @ViewBuilder private var liveDetail: some View {
        switch tab {
        case .general:
            GeneralSettingsView(
                settings: settings,
                loginItem: loginItem,
                onDockVisibilityChange: onDockVisibilityChange,
                isVisible: visibility.isVisible, sync: .shared
            )
        case .appearance:
            AppearanceSettingsView(settings: settings)
        case .profiles:
            ProfilesSettingsView(
                engine: ProfileEngine.shared, sync: SettingsSync.shared, sources: SystemConditionSources.shared
            )
        case .sessions:
            DurationSettingsView(settings: settings, tab: $tab, isVisible: visibility.isVisible)
        case .updates:
            UpdatesSettingsView(settings: settings, updater: UpdaterService.shared)
        case .maintenance:
            MaintenanceSettingsView(maintenance: maintenance, isVisible: visibility.isVisible)
        case .feedback:
            FeedbackSettingsView(model: feedback)
        }
    }
}

/// Tahoe's System Settings layout, built as a custom split so the 52pt top bar
/// (traffic lights · sidebar header · detail title + divider) lines up exactly
/// with the design — instead of NavigationSplitView's own chrome.
struct SettingsWindowLayout<Detail: View>: View {
    @Binding var tab: SettingsTab
    @ViewBuilder let detail: Detail

    private let topBar: CGFloat = 52

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                Text(tab.title)
                    .font(.macTitle3)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .frame(height: topBar)
                Divider()
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: SettingsWindowSize.width)
        .frame(minHeight: SettingsWindowSize.minHeight, maxHeight: .infinity)
        .ignoresSafeArea()  // the window draws its content under the transparent title bar
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: topBar)          // traffic-light strip
            HStack(spacing: 10) {
                Image("AppGlyph").resizable().frame(width: 34, height: 34)
                    .accessibilityHidden(true)  // decorative: the name is right next to it
                VStack(alignment: .leading, spacing: 1) {
                    Text("Open Caffeine").font(.macHeadline)
                    Text("Version \(appVersion)").font(.macSubheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 4)

            // A real List, so arrow keys and VoiceOver work as in any Mac sidebar.
            List(selection: selectedTab) {
                ForEach(SettingsTab.allCases) { SidebarRow(tab: $0) }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 216)
        .background(.regularMaterial)
    }

    /// Clicking the empty area below the rows clears a List's selection; ignore that.
    private var selectedTab: Binding<SettingsTab?> {
        Binding(get: { tab }, set: { if let newTab = $0 { tab = newTab } })
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
}

/// Sidebar row with a colored glyph tile (System Settings style).
private struct SidebarRow: View {
    let tab: SettingsTab

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: tab.systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(tab.tint, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
            Text(tab.title).font(.macBody)
        }
        .frame(height: 26)
    }
}

#if DEBUG
#Preview("All tabs") { SettingsCanvas(.general, window: true) }
#Preview("Dark · Empty") {
    SettingsCanvas(.general, populated: false, window: true).preferredColorScheme(.dark)
}
#endif
