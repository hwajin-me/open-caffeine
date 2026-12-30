import SwiftUI

// What the Settings tabs are built from: SwiftUI's grouped form, which is what System
// Settings uses. View shells — excluded from the coverage gate.

/// A tab's body.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
            .scrollContentBackground(.hidden)  // the window's own color shows through
            .toggleStyle(.switch)
            .controlSize(.small)
    }
}

/// A switch with an optional line of explanation, which VoiceOver reads as its hint.
struct SettingsToggle: View {
    private let title: String
    private let subtitle: String?
    @Binding private var isOn: Bool

    init(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) { SettingsLabel(title, subtitle: subtitle) }
    }
}

/// A row's title and optional explanation.
struct SettingsLabel: View {
    private let title: String
    private let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        Text(title)
        if let subtitle {
            Text(subtitle).font(.macSubheadline).foregroundStyle(.secondary)
        }
    }
}

/// A line about the row above it, e.g. why something isn't working.
struct SettingsNotice<Action: View>: View {
    let text: String
    var isProblem = true
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 6) {
            if isProblem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
        }
        .font(.macSubheadline)
    }
}

extension SettingsNotice where Action == EmptyView {
    init(text: String, isProblem: Bool = true) {
        self.init(text: text, isProblem: isProblem) { EmptyView() }
    }
}

#if DEBUG
#Preview("Form controls") {
    @Previewable @State var enabled = true
    SettingsForm {
        SettingsToggle("Keep display awake", isOn: $enabled)
        SettingsNotice(text: "Waiting for approval.")
        SettingsNotice(text: "Synced just now.", isProblem: false)
    }.frame(width: 460, height: 220)
}
#endif
