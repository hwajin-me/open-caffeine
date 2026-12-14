import Foundation

/// How long the Mac must go untouched before its displays are darkened, in minutes.
enum DimDelay: Int, CaseIterable {
    case one = 1
    case two = 2
    case five = 5
    case ten = 10
    case fifteen = 15
    case thirty = 30

    static let defaultDelay = DimDelay.five

    var timeInterval: TimeInterval { TimeInterval(rawValue * 60) }

    var label: String { self == .one ? "1 minute" : "\(rawValue) minutes" }
}
