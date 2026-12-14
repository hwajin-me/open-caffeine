import Foundation

/// A display that is on and lets software set its brightness.
struct ControllableDisplay: Equatable {
    let id: String
    let hardware: String
    /// Its `CGDirectDisplayID`, only good until displays are connected or disconnected.
    let number: UInt32
}

/// Seam over the hardware brightness of the displays, from 0 to 1. The live
/// implementation is `DisplayServicesBrightness`.
protocol BrightnessControlling {
    func displays() -> [ControllableDisplay]
    func brightness(of display: ControllableDisplay) -> Float?
    /// May take a moment to show, so success is judged by reading the level later.
    func setBrightness(_ level: Float, of display: ControllableDisplay)
}

/// How darkened displays get their brightness back: shared by the app and the guard
/// that takes over when the app dies.
enum BrightnessRestoration {
    /// At or below this a display counts as dark already, so it is never an original level.
    static let dark: Float = 0.02
    /// Bright enough to find your way around.
    static let usable: Float = 0.2
    /// Waits between passes. Later ones only happen while a display isn't back yet.
    static let delays: [TimeInterval] = [0.25, 1, 2, 4, 8, 15, 30]

    /// Whether `current` is still too dark for a display that was at `original`.
    ///
    /// Any level that is usable, or as bright as before, stays: somebody else (the
    /// brightness keys, BetterDisplay, auto-brightness) chose it in the meantime. A
    /// lower one is more likely a step up from black than a choice.
    static func isTooDark(_ current: Float, original: Float) -> Bool {
        current < min(original - dark, usable)
    }

    /// Gives every display in `entries` that is too dark its level back, and returns
    /// the entries to look at again. Displays that are off or disconnected stay in it.
    ///
    /// - Parameter attempt: Counts up from 0 as the waits in `delays` pass. The first
    ///   two never finish an entry: a brightness key that ended the dimming may only
    ///   take effect after the level was put back, starting from black.
    static func pass(
        _ entries: [DimmedDisplay], on control: BrightnessControlling, attempt: Int
    ) -> [DimmedDisplay] {
        let online = control.displays()
        return entries.compactMap { entry in
            guard let display = display(for: entry, in: online, entries: entries, control: control) else {
                return entry
            }
            // A level that can't be read counts as dark: better too bright than black.
            if isTooDark(control.brightness(of: display) ?? 0, original: entry.level) {
                control.setBrightness(entry.level, of: display)
            } else if attempt >= 2 {
                return nil
            }
            var entry = entry
            entry.id = display.id
            return entry
        }
    }

    /// The entry's display, or else a dark one with the same vendor, model and serial
    /// number that no other entry speaks for.
    private static func display(
        for entry: DimmedDisplay,
        in online: [ControllableDisplay],
        entries: [DimmedDisplay],
        control: BrightnessControlling
    ) -> ControllableDisplay? {
        online.first { $0.id == entry.id } ?? online.first { candidate in
            candidate.hardware == entry.hardware
                && !entries.contains { $0.id == candidate.id }
                && control.brightness(of: candidate).map { $0 <= dark } == true
        }
    }
}

/// What the guard process does once the app is gone without saying goodbye.
struct BrightnessGuard {
    let journal: BrightnessJournalStoring
    let control: BrightnessControlling
    /// The launch of the app this guard belongs to.
    let owner: String
    let wait: (TimeInterval) -> Void

    /// Restores right away, then checks and retries for about a minute. What is left
    /// after that (a disconnected display) waits for the app's next launch.
    func appDidVanish() {
        for (attempt, delay) in ([0] + BrightnessRestoration.delays).enumerated() {
            wait(delay)
            guard let current = journal.load(), current.owner == owner else { return }
            let left = BrightnessRestoration.pass(current.displays, on: control, attempt: attempt)
            if left != current.displays {
                try? journal.save(BrightnessJournal(owner: owner, displays: left))
            }
        }
    }
}
