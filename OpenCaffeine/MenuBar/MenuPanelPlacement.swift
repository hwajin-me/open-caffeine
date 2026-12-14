import AppKit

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

    /// The height to squeeze the card into, or `nil` if it fits as it is.
    static func limitedHeight(forCardHeight height: CGFloat, visibleFrame: CGRect?) -> CGFloat? {
        guard let visibleFrame, height > visibleFrame.height else { return nil }
        return visibleFrame.height
    }

    /// Clear space in the window around the card, for the shadow that glass draws;
    /// without it the shadow ends in a hard edge. At the top only as much as `gap`, so
    /// the window never covers the menu bar.
    static let shadowSpace = NSEdgeInsets(top: gap, left: 32, bottom: 40, right: 32)

    /// The card's size in a window of `windowSize`.
    static func cardSize(in windowSize: CGSize) -> CGSize {
        CGSize(
            width: windowSize.width - shadowSpace.left - shadowSpace.right,
            height: windowSize.height - shadowSpace.top - shadowSpace.bottom
        )
    }

    /// The window's bottom-left corner when the card's is at `cardOrigin`.
    static func windowOrigin(forCardAt cardOrigin: CGPoint) -> CGPoint {
        CGPoint(x: cardOrigin.x - shadowSpace.left, y: cardOrigin.y - shadowSpace.bottom)
    }

    /// Whether a point in the window is on the card, not on the clear space around it.
    static func cardContains(_ point: CGPoint, windowSize: CGSize) -> Bool {
        CGRect(
            origin: CGPoint(x: shadowSpace.left, y: shadowSpace.bottom), size: cardSize(in: windowSize)
        ).contains(point)
    }
}
