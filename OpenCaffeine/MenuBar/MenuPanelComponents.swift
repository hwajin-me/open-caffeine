import SwiftUI

// The pieces `MenuPanelView` is built from. View shells — excluded from the
// coverage gate.

/// The panel's only glass layer. Controls sit on it with plain fills, since glass on
/// glass has nothing to refract. The thin wash of window color keeps text readable
/// when the wallpaper is busy or the opposite of the appearance.
struct PanelCard: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private let shape = RoundedRectangle(cornerRadius: Tokens.Panel.radius, style: .continuous)
    private let windowColor = Color(nsColor: .windowBackgroundColor)

    func body(content: Content) -> some View {
        card(content)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(.primary.opacity(0.6)).allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder private func card(_ content: Content) -> some View {
        if reduceTransparency {
            content
                // Glass brings its own shadow; this stands in for it.
                .background(shape.fill(windowColor).shadow(color: .black.opacity(0.25), radius: 12, y: 5))
                .overlay(shape.strokeBorder(.primary.opacity(0.15)).allowsHitTesting(false))
        } else {
            content
                .background(shape.fill(windowColor.opacity(contrast == .increased ? 0.85 : 0.5)))
                .glassEffect(.regular, in: shape)
        }
    }
}

extension EnvironmentValues {
    /// Set when the screen is too short for the whole panel.
    @Entry var panelHeightLimit: CGFloat?
}

/// Lets the panel's content scroll on a screen that is too short for it, keeping the
/// control the keyboard is on in view.
struct PanelScrolling: ViewModifier {
    let focused: MenuPanelControl?
    @Environment(\.panelHeightLimit) private var limit

    func body(content: Content) -> some View {
        if let limit {
            ScrollViewReader { reader in
                ScrollView { content }
                    .frame(height: limit)
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.Panel.radius, style: .continuous))
                    .onChange(of: focused) { _, control in
                        if let control { reader.scrollTo(control, anchor: .center) }
                    }
            }
        } else {
            content
        }
    }
}

extension Color {
    /// Quieter text that stays at 4.5:1 on the card; `.secondary` is fainter than that
    /// over light or dark wallpapers.
    static let panelSecondary = Color.primary.opacity(0.75)
}

/// Marks a control the keyboard can reach: draws the focus ring just outside its
/// `shape` and lets VoiceOver follow. SwiftUI's own focus stays off, because
/// `MenuPanelFocus` moves the focus here.
struct PanelFocusTarget<Outline: InsettableShape>: ViewModifier {
    let control: MenuPanelControl
    let isFocused: Bool
    let spokenControl: AccessibilityFocusState<MenuPanelControl?>.Binding
    let shape: Outline

    func body(content: Content) -> some View {
        content
            .focusable(false)
            .focusEffectDisabled()
            .accessibilityFocused(spokenControl, equals: control)
            .id(control)  // for `PanelScrolling`
            .overlay {
                if isFocused {
                    shape.inset(by: -4)
                        .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// A flat control on the glass: a quiet fill that deepens under the pointer and
/// again when pressed.
struct PanelButtonStyle<Outline: InsettableShape>: ButtonStyle {
    enum Look {
        /// No fill until the pointer is over it.
        case plain
        case quiet
        /// Chosen, but nothing is running: neutral, so it can't pass for active.
        case chosen
        /// On right now; the only use of the accent color.
        case active
    }

    let look: Look
    let shape: Outline

    func makeBody(configuration: Configuration) -> some View {
        PanelButtonBody(look: look, shape: shape, configuration: configuration)
    }
}

private struct PanelButtonBody<Outline: InsettableShape>: View {
    let look: PanelButtonStyle<Outline>.Look
    let shape: Outline
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false
    @Environment(\.self) private var environment

    private var accent: AccentContrast.Pair {
        AccentContrast.pair(for: Color.accentColor.resolve(in: environment))
    }

    private var fill: Color {
        switch look {
        case .plain: return .clear
        case .quiet: return .primary.opacity(0.08)
        case .chosen: return .primary.opacity(0.24)
        case .active: return Color(accent.background)
        }
    }

    private var textColor: Color {
        switch look {
        case .plain: return hovering ? .primary : .panelSecondary
        case .quiet, .chosen: return .primary
        case .active: return accent.text
        }
    }

    private var feedback: Double {
        if configuration.isPressed { return 0.16 }
        return hovering ? 0.08 : 0
    }

    var body: some View {
        configuration.label
            .foregroundStyle(textColor)
            .background(shape.fill(.primary.opacity(feedback)))
            .background(shape.fill(fill))
            .overlay {
                if environment.colorSchemeContrast == .increased, look != .plain {
                    shape.strokeBorder(.primary.opacity(look == .chosen ? 1 : 0.5))
                }
            }
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

struct ProgressRing: View {
    var progress: Double
    var size: CGFloat
    var lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(Color.primary.opacity(0.1), lineWidth: lineWidth)
            Circle().inset(by: lineWidth / 2)
                .trim(from: 0, to: progress)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // Short, not the whole second between ticks: the glass panel redraws while it runs.
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress)
        }
        .frame(width: size, height: size)
    }
}

/// The prototype's line-art cup glyph (ported from the design's `cup` SVG path,
/// 20×20 viewBox): a mug body + handle, drawn stroked rather than filled.
struct CupShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 20
        func pt(_ unitX: CGFloat, _ unitY: CGFloat) -> CGPoint {
            CGPoint(x: unitX * scale, y: unitY * scale)
        }
        var path = Path()
        // Cup body: flat top, straight sides, rounded bottom.
        path.move(to: pt(4, 8))
        path.addLine(to: pt(15, 8))
        path.addLine(to: pt(15, 12.5))
        path.addQuadCurve(to: pt(10.5, 17), control: pt(15, 17))
        path.addLine(to: pt(8.5, 17))
        path.addQuadCurve(to: pt(4, 12.5), control: pt(4, 17))
        path.addLine(to: pt(4, 8))
        path.closeSubpath()
        // Handle loop on the right.
        path.move(to: pt(15, 9.5))
        path.addLine(to: pt(17, 9.5))
        path.addQuadCurve(to: pt(17, 13.9), control: pt(19.2, 11.7))
        path.addLine(to: pt(15, 13.9))
        // Two steam wisps above the cup.
        path.move(to: pt(7, 2.5))
        path.addCurve(to: pt(7, 5), control1: pt(6.3, 3.3), control2: pt(6.3, 4.2))
        path.move(to: pt(10.5, 2.5))
        path.addCurve(to: pt(10.5, 5), control1: pt(9.8, 3.3), control2: pt(9.8, 4.2))
        return path
    }
}

/// The big on/off button: a solid accent disc while awake, like an active module in
/// Control Center.
struct CupButton: View {
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CupShape()
                .stroke(style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                .opacity(active ? 1 : 0.7)
                .frame(width: 44, height: 44)
                .frame(width: Tokens.Panel.badge, height: Tokens.Panel.badge)
        }
        .buttonStyle(PanelButtonStyle(look: active ? .active : .quiet, shape: Circle()))
    }
}

struct Chip: View {
    static let shape = RoundedRectangle(cornerRadius: Tokens.Panel.controlRadius, style: .continuous)

    let label: String
    /// What VoiceOver reads: "5 min" rather than "5m", "Forever" rather than "∞".
    let spokenLabel: String
    let selected: Bool
    /// Whether a session is running: only then does a selected chip get the accent color.
    let sessionActive: Bool
    let action: () -> Void

    private var look: PanelButtonStyle<RoundedRectangle>.Look {
        guard selected else { return .quiet }
        return sessionActive ? .active : .chosen
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(selected ? .macHeadline : .macControl)
                .frame(maxWidth: .infinity).frame(height: Tokens.Panel.chip)
        }
        .buttonStyle(PanelButtonStyle(look: look, shape: Self.shape))
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A compact action button. The visible title is short so the tiles of a row fit
/// side by side; VoiceOver reads the full `spokenTitle`.
struct ActionTile: View {
    static let shape = Chip.shape

    let icon: String
    let title: String
    let spokenTitle: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Icon above title: three tiles share a row.
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(title).font(.macControl).lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity).frame(height: Tokens.Panel.tile)
        }
        .buttonStyle(PanelButtonStyle(look: .quiet, shape: Self.shape))
        .help(help)
        .accessibilityLabel(spokenTitle)
    }
}

/// A small text button: "+15 min" and the footer.
struct PanelTextButton: View {
    static let shape = Capsule(style: .continuous)

    let title: String
    var look = PanelButtonStyle<Capsule>.Look.plain
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.macControl).padding(.horizontal, 10).frame(height: 24)
        }
        .buttonStyle(PanelButtonStyle(look: look, shape: Self.shape))
    }
}

/// One setting: title, native switch, and a line for anything that needs the user's
/// attention. The height never changes, whether or not there is a note.
struct PanelSwitchRow<Focus: ViewModifier, Note: View>: View {
    let title: String
    /// Read by VoiceOver after the switch.
    var hint: String?
    @Binding var isOn: Bool
    let focus: Focus
    @ViewBuilder let note: Note

    var body: some View {
        HStack(spacing: Tokens.Panel.gap) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.macBody).accessibilityHidden(true)  // the switch speaks it
                note.font(.macSubheadline).lineLimit(1)
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityHint(hint ?? "")
                .modifier(focus)
        }
        .frame(height: Tokens.Panel.switchRow)
    }
}

extension PanelSwitchRow where Note == EmptyView {
    init(title: String, isOn: Binding<Bool>, focus: Focus) {
        self.init(title: title, isOn: isOn, focus: focus) { EmptyView() }
    }
}

#if DEBUG
#Preview("Panel controls") { PanelCanvas(.minutes(30)) }
#endif
