import SwiftUI

// The pieces `MenuPanelView` is built from. View shells — excluded from the
// coverage gate.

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

struct StatusPill: View {
    let active: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(active ? Color.green : Color.secondary)
                .frame(width: 7, height: 7)
                .shadow(color: active ? .green.opacity(0.8) : .clear, radius: 2.5)
            Text(active ? "Awake" : "Idle").font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9).frame(height: 22)
        .background(.quaternary, in: Capsule())
    }
}

struct ProgressRing: View {
    var progress: Double
    var size: CGFloat
    var lineWidth: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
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

struct CupBadge: View {
    let active: Bool
    var body: some View {
        CupShape()
            .stroke(
                active ? Color.accentColor : Color.secondary,
                style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
            )
            .frame(width: 46, height: 46)
            .frame(width: 90, height: 90)
            .background(
                Circle().fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
            )
    }
}

struct Chip: View {
    static let shape = RoundedRectangle(cornerRadius: 8)

    let label: String
    /// What VoiceOver reads: "5 min" rather than "5m", "Forever" rather than "∞".
    let spokenLabel: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.self) private var environment

    private var labelColor: Color {
        guard selected else { return .primary }
        return AccentContrast.needsDarkText(on: Color.accentColor.resolve(in: environment)) ? .black : .white
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .frame(maxWidth: .infinity).frame(height: Tokens.Space.chip)
                .foregroundStyle(labelColor)
                .background {
                    Self.shape
                        .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                }
                .overlay {
                    if !selected {
                        Self.shape.strokeBorder(.primary.opacity(0.08))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Makes the running session longer. Sits beside the countdown.
struct ExtendButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("+\(MenuPanelControl.extensionMinutes) min")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 9).frame(height: 24)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Makes this session \(MenuPanelControl.extensionMinutes) minutes longer.")
        .accessibilityLabel("Add \(MenuPanelControl.extensionMinutes) minutes")
    }
}

/// A half-width action button. The visible title is short so two fit side by
/// side; VoiceOver reads the full `spokenTitle`.
struct ActionTile: View {
    static let shape = RoundedRectangle(cornerRadius: 10)

    let icon: String
    let title: String
    let spokenTitle: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(title).font(.macControl).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity).frame(height: 42)
            .background(Self.shape.fill(.primary.opacity(0.05)))
            .overlay(
                Self.shape
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(spokenTitle)
    }
}

struct FootButton: View {
    static let shape = RoundedRectangle(cornerRadius: 7)

    let icon: String
    let title: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 8).frame(height: 26)
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .background {
                if hovering { Self.shape.fill(.quaternary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
