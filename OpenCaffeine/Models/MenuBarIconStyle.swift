import Foundation

/// The menu-bar icon the user picks in Settings. Each style has an idle and an
/// awake form (see `MenuBarGlyphArtwork`). Raw values are stored in the user's
/// preferences, so never rename them. Cases are in the picker's reading order.
enum MenuBarIconStyle: String, CaseIterable, Identifiable {
    case macBook
    case sunrise
    case outlineMug
    case outlineToGo
    case outlineSaucer
    case dot
    case coffeeType1
    case coffeeType2
    case coffeeType3

    /// Used until the user picks a style, and for a stored value this version
    /// doesn't know.
    static let defaultStyle = MenuBarIconStyle.macBook

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .macBook: return "MacBook"
        case .outlineMug: return "Outline Mug"
        case .outlineToGo: return "Outline To-Go"
        case .outlineSaucer: return "Outline Saucer"
        case .dot: return "Dot"
        case .coffeeType1: return "Solid Mug"
        case .coffeeType2: return "Solid To-Go"
        case .coffeeType3: return "Solid Saucer"
        case .sunrise: return "Sunrise"
        }
    }
}
