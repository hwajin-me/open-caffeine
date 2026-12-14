import SwiftUI

/// Makes text readable on the user's accent color.
enum AccentContrast {
    /// WCAG AA for small text.
    static let minimumContrast: Float = 4.5
    /// White is what macOS puts on an accent color. Below this, reaching
    /// `minimumContrast` with white would take a visibly different, muddy color, so
    /// light accents such as yellow, orange and green keep theirs and get dark text.
    static let minimumWhiteContrast: Float = 3

    struct Pair: Equatable {
        let background: Color.Resolved
        let usesDarkText: Bool

        var text: Color { usesDarkText ? .black : .white }
    }

    /// The accent to fill with and its text color. Blue, red and the like are
    /// darkened just enough for white text.
    static func pair(for accent: Color.Resolved) -> Pair {
        let contrast = whiteContrast(on: accent)
        if contrast < minimumWhiteContrast { return Pair(background: accent, usesDarkText: true) }
        guard contrast < minimumContrast else { return Pair(background: accent, usesDarkText: false) }
        // Luminance is linear in these components, so one factor gives the exact contrast.
        let factor = (1.05 / minimumContrast - 0.05) / luminance(of: accent)
        var background = accent
        background.linearRed *= factor
        background.linearGreen *= factor
        background.linearBlue *= factor
        return Pair(background: background, usesDarkText: false)
    }

    /// WCAG contrast ratio between white text and `background`.
    static func whiteContrast(on background: Color.Resolved) -> Float {
        1.05 / (luminance(of: background) + 0.05)
    }

    private static func luminance(of color: Color.Resolved) -> Float {
        0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
    }
}
