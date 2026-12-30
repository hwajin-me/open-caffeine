import SwiftUI

/// Grid of every menu-bar icon style. Each option shows the idle and the awake
/// form side by side. View shell — excluded from the coverage gate.
struct MenuBarIconPicker: View {
    @Binding var selection: MenuBarIconStyle

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(MenuBarIconStyle.allCases) { style in
                MenuBarIconOption(style: style, isSelected: style == selection) { selection = style }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu bar icon")
    }
}

/// One style. Selection shows as a checkmark, a heavier border and a bolder name,
/// so it doesn't depend on the accent color.
private struct MenuBarIconOption: View {
    let style: MenuBarIconStyle
    let isSelected: Bool
    let select: () -> Void

    private let shape = RoundedRectangle(cornerRadius: Tokens.Radius.medium)

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    glyph(isAwake: false)
                    glyph(isAwake: true)
                }
                Text(style.displayName)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .background(shape.fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(shape.strokeBorder(
                isSelected ? Color.accentColor : Color(nsColor: .separatorColor),
                lineWidth: isSelected ? 2 : 1
            ))
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(4)
                }
            }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func glyph(isAwake: Bool) -> some View {
        Image(nsImage: MenuBarGlyphRenderer.image(MenuBarIcon(style: style, isAwake: isAwake), side: 22))
    }
}

#if DEBUG
#Preview("All icons") {
    @Previewable @State var icon = MenuBarIconStyle.outlineMug
    MenuBarIconPicker(selection: $icon).padding().frame(width: 470)
}
#endif
