import CoreGraphics

/// Brings a window back when the display it was on is gone. A hidden window keeps
/// its old frame, so it would reopen where nobody can see it.
enum WindowPlacement {
    /// How much of the window's top edge must show for it to be found and dragged.
    static let minimumGrip = CGSize(width: 100, height: 28)

    /// The frame to move the window to, or `nil` if it can stay. `screens` are the
    /// usable areas of every display; the window is centered on `preferred`.
    static func rescuedFrame(for frame: CGRect, screens: [CGRect], preferred: CGRect?) -> CGRect? {
        guard let target = preferred ?? screens.first,
              !screens.contains(where: { isReachable(frame, on: $0) }) else { return nil }
        let height = min(frame.height, target.height)
        return CGRect(
            x: max(target.minX, target.midX - frame.width / 2),
            y: target.midY - height / 2,
            width: frame.width,
            height: height
        )
    }

    private static func isReachable(_ frame: CGRect, on screen: CGRect) -> Bool {
        let topEdge = CGRect(
            x: frame.minX, y: frame.maxY - minimumGrip.height, width: frame.width, height: minimumGrip.height
        )
        let visible = topEdge.intersection(screen)
        // Part of it may be under the menu bar or Dock, so half the height will do.
        return visible.width >= min(minimumGrip.width, frame.width) && visible.height >= minimumGrip.height / 2
    }
}
