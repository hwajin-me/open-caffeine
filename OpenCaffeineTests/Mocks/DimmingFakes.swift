import Foundation
@testable import OpenCaffeine

/// Time that only moves when a test says so.
final class ManualTime {
    private(set) var now: TimeInterval = 1000
    private var pending: [(due: TimeInterval, work: () -> Void)] = []

    var nextDelay: TimeInterval? { pending.map(\.due).min().map { $0 - now } }

    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        pending.append((now + delay, work))
    }

    func advance(by seconds: TimeInterval) {
        let end = now + seconds
        while let index = pending.indices.min(by: { pending[$0].due < pending[$1].due }), pending[index].due <= end {
            let next = pending.remove(at: index)
            now = max(now, next.due)
            next.work()
        }
        now = end
    }
}

/// What the parts of the dimmer did, in order.
final class DimmingLog {
    var events: [String] = []
}

/// Displays that exist only in memory. They keep their level while disconnected, like
/// the real ones.
final class FakeDisplays: BrightnessControlling {
    struct Screen {
        var level: Float
        var hardware = "1-2-3"
        var isOnline = true
        var isStuck = false
        var isReadable = true
    }

    var screens: [String: Screen]
    private let log: DimmingLog
    private(set) var setCount = 0

    init(_ levels: [String: Float], log: DimmingLog = DimmingLog()) {
        screens = levels.reduce(into: [:]) { $0[$1.key] = Screen(level: $1.value, hardware: "hw-" + $1.key) }
        self.log = log
    }

    func level(_ id: String) -> Float? { screens[id]?.level }

    func displays() -> [ControllableDisplay] {
        screens.filter(\.value.isOnline).sorted { $0.key < $1.key }
            .map { ControllableDisplay(id: $0.key, hardware: $0.value.hardware, number: 0) }
    }

    func brightness(of display: ControllableDisplay) -> Float? {
        screens[display.id].flatMap { $0.isReadable ? $0.level : nil }
    }

    func setBrightness(_ level: Float, of display: ControllableDisplay) {
        setCount += 1
        log.events.append("set \(display.id) \(level)")
        if screens[display.id]?.isStuck == false { screens[display.id]?.level = level }
    }
}

final class FakeJournal: BrightnessJournalStoring {
    var stored: BrightnessJournal?
    var saveFails = false
    private let log: DimmingLog

    init(log: DimmingLog = DimmingLog()) { self.log = log }

    func load() -> BrightnessJournal? { stored }

    func save(_ journal: BrightnessJournal) throws {
        if saveFails { throw CocoaError(.fileWriteOutOfSpace) }
        log.events.append("save \(journal.displays.count)")
        stored = journal.displays.isEmpty ? nil : journal
    }
}

final class FakeGuardian: BrightnessGuarding {
    var startFails = false
    private(set) var isRunning = false
    private let log: DimmingLog

    init(log: DimmingLog = DimmingLog()) { self.log = log }

    func start(owner: String) -> Bool {
        if startFails { return false }
        log.events.append("guard")
        isRunning = true
        return true
    }

    func dismiss() { isRunning = false }
}

final class FakeCover: ScreenCovering {
    var isScreenWatched = false
    private(set) var isShown = false
    private(set) var showCount = 0

    func show() {
        isShown = true
        showCount += 1
    }

    func hide() { isShown = false }
}
