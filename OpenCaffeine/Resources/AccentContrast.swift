import SwiftUI

/// Picks readable text for a background in the user's accent color.
enum AccentContrast {
    /// White is what macOS puts on an accent color, so it stays unless it would be
    /// hard to read. Only light accents such as yellow, orange and green fall below.
    static let minimumWhiteContrast: Float = 3

    static func needsDarkText(on background: Color.Resolved) -> Bool {
        whiteContrast(on: background) < minimumWhiteContrast
    }

    /// WCAG contrast ratio between white text and `background`.
    static func whiteContrast(on background: Color.Resolved) -> Float {
        let luminance = 0.2126 * background.linearRed
            + 0.7152 * background.linearGreen
            + 0.0722 * background.linearBlue
        return 1.05 / (luminance + 0.05)
    }
}
