import SwiftUI

// macOS 26 (Tahoe) design tokens, mapped to native system semantics so dark
// mode and the user's accent tint come for free. Pure declarative styling —
// excluded from the coverage gate alongside the SwiftUI view bodies.

enum Tokens {
    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let large: CGFloat = 12
        static let xLarge: CGFloat = 16
        static let xxLarge: CGFloat = 22
        static let pill: CGFloat = 999
    }

    enum Space {
        static let row: CGFloat = 44     // grouped settings row min height
    }

    /// The menu panel: one glass card on a 4-point grid.
    enum Panel {
        static let width: CGFloat = 320
        static let padding: CGFloat = 16
        static let radius: CGFloat = 26
        /// Concentric with the card: its radius less the padding.
        static let controlRadius = radius - padding
        static let section: CGFloat = 16  // between groups
        static let gap: CGFloat = 8       // between controls of a group
        static let chip: CGFloat = 28
        static let tile: CGFloat = 36
        static let switchRow: CGFloat = 32  // fits a title and a one-line note
        static let badge: CGFloat = 88
        static let ring: CGFloat = 112
    }
}

extension Font {
    /// HIG macOS text styles (point sizes from the Tahoe type scale).
    static let macControl = Font.system(size: 13, weight: .medium)
    static let macHeadline = Font.system(size: 13, weight: .semibold)
    static let macBody = Font.system(size: 13)
    static let macCallout = Font.system(size: 12)
    static let macSubheadline = Font.system(size: 11)
    static let macTitle2 = Font.system(size: 17)
    static let macTitle3 = Font.system(size: 15, weight: .semibold)

    /// Rounded, tabular countdown readout (matches `--font-rounded`).
    static func macCountdown(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold, design: .rounded).monospacedDigit()
    }
}
