import Foundation

/// The menu panel's "now". It ticks once a second only while the panel is on
/// screen. The panel's SwiftUI view stays alive while hidden, so a timer owned by
/// the view would wake the app every second for as long as it runs. Nothing on the
/// panel changes with time unless a timed session is running, so it also rests then.
@MainActor
final class PanelClock: ObservableObject {
    @Published private(set) var now: Date

    private let interval: TimeInterval
    private let currentDate: () -> Date
    private(set) var timer: Timer?
    private var isOpen = false

    /// Whether a timed session is running.
    var hasCountdown = true {
        didSet { if hasCountdown != oldValue, isOpen { start() } }
    }

    init(interval: TimeInterval = 1, currentDate: @escaping () -> Date = Date.init) {
        self.interval = interval
        self.currentDate = currentDate
        self.now = currentDate()
    }

    deinit { timer?.invalidate() }

    var isRunning: Bool { timer != nil }

    /// Starts ticking. Also refreshes `now` right away, so a panel that was hidden
    /// for a while never opens on a stale countdown.
    func start() {
        isOpen = true
        tick()
        guard hasCountdown else { return stopTimer() }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = interval / 10  // lets macOS group the wake-up with others
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        isOpen = false
        stopTimer()
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func tick() {
        let instant = currentDate()
        if now != instant { now = instant }
    }
}
