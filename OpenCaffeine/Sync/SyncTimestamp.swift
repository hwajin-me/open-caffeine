import Foundation

/// When a setting was changed, in whole milliseconds. Written as ISO 8601 text.
/// Whole numbers, because a `Date` can come back a millisecond off after a round
/// trip through text, and two Macs would then keep correcting each other.
struct SyncTimestamp: Equatable, Comparable {
    /// The years 2000 to 2100. Anything else in a file is damage, not a clock.
    static let validMilliseconds: ClosedRange<Int64> = 946_684_800_000...4_102_444_800_000

    let milliseconds: Int64

    init(milliseconds: Int64) {
        let valid = Self.validMilliseconds
        self.milliseconds = min(max(milliseconds, valid.lowerBound), valid.upperBound)
    }

    init(_ date: Date) {
        let valid = Self.validMilliseconds
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        // Clamped as a `Double`: converting one that doesn't fit an `Int64` would crash.
        self.milliseconds = Int64(min(max(milliseconds, Double(valid.lowerBound)), Double(valid.upperBound)))
    }

    init?(text: String) {
        let whole = Date.ISO8601FormatStyle()
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? fractional.parse(text)) ?? (try? whole.parse(text)) else { return nil }
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        let valid = Self.validMilliseconds
        guard milliseconds >= Double(valid.lowerBound), milliseconds <= Double(valid.upperBound) else { return nil }
        self.milliseconds = Int64(milliseconds)
    }

    var text: String {
        let seconds = Date(timeIntervalSince1970: TimeInterval(milliseconds / 1000))
        let fraction = String(format: ".%03dZ", Int(milliseconds % 1000))
        return seconds.formatted(Date.ISO8601FormatStyle()).replacingOccurrences(of: "Z", with: fraction)
    }

    /// The time for a change made now, to a setting last changed at `previous`.
    /// Always later than `previous`, even if the Mac that made that change has a
    /// clock that runs ahead of this one's.
    static func next(after previous: SyncTimestamp?, now: Date) -> SyncTimestamp {
        let now = SyncTimestamp(now)
        guard let previous, now <= previous else { return now }
        return SyncTimestamp(milliseconds: previous.milliseconds + 1)
    }

    static func < (lhs: SyncTimestamp, rhs: SyncTimestamp) -> Bool {
        lhs.milliseconds < rhs.milliseconds
    }
}
