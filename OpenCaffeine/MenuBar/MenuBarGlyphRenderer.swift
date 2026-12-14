import AppKit

/// Builds the image shown in the menu bar and in the Settings picker. It is drawn
/// on demand at the scale of the display it appears on, so it is sharp at 1x and
/// 2x, and it is a template, so macOS colors it for light, dark and highlighted
/// menu bars.
enum MenuBarGlyphRenderer {
    static func image(_ icon: MenuBarIcon, side: CGFloat = MenuBarGlyphArtwork.side) -> NSImage {
        let size = NSSize(width: side, height: side)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(.black)
            context.setStrokeColor(.black)
            let scale = side / MenuBarGlyphArtwork.side
            context.scaleBy(x: scale, y: scale)
            MenuBarGlyphArtwork(icon).draw(in: context)
            return true
        }
        image.isTemplate = true
        return image
    }
}
