import CoreGraphics

/// Where the menu panel goes: centered under the status item, moved only as far as
/// needed to stay on the screen's usable area.
enum MenuPanelPlacement {
    static let gap: CGFloat = 6
    static let sideMargin: CGFloat = 8

    /// The panel's bottom-left corner in screen coordinates. If the panel doesn't
    /// fit, its top and left edges stay visible.
    static func origin(below button: CGRect, panelSize: CGSize, visibleFrame: CGRect?) -> CGPoint {
        let centered = CGPoint(x: button.midX - panelSize.width / 2, y: button.minY - panelSize.height - gap)
        guard let visible = visibleFrame else { return centered }
        let leftmost = visible.minX + sideMargin
        let rightmost = visible.maxX - sideMargin - panelSize.width
        return CGPoint(
            x: max(leftmost, min(centered.x, rightmost)),
            y: min(visible.maxY - panelSize.height, max(centered.y, visible.minY))
        )
    }
}
