import Foundation
@testable import OpenCaffeine

/// Time that only moves when a test says so.
final class ManualTime {
    private(set) var now: TimeInterval = 1000
    private struct Work {
        let due: TimeInterval
        let tag: String?
        let work: () -> Void
    }

    private var pending: [Work] = []
    private var suspended: [Work] = []

    var nextDelay: TimeInterval? { pending.map(\.due).min().map { $0 - now } }

    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        schedule(delay, tag: nil, work)
    }

    /// `tag` names the process the work belongs to, so it can die with it.
    func schedule(_ delay: TimeInterval, tag: String?, _ work: @escaping () -> Void) {
        pending.append(Work(due: now + delay, tag: tag, work: work))
    }

    func removeAll(tagged tag: String) { pending.removeAll { $0.tag == tag } }
    func removeAll(keeping tags: Set<String>) { pending.removeAll { !tags.contains($0.tag ?? "") } }

    /// What a stopped process wanted to do, it does late.
    func suspend(_ tag: String) {
        suspended += pending.filter { $0.tag == tag }
        removeAll(tagged: tag)
    }

    func resume(_ tag: String) {
        pending += suspended.filter { $0.tag == tag }
        suspended.removeAll { $0.tag == tag }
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

    /// A journal on disk that can't be read for the moment.
    var isUnreadable = false
    /// A journal on disk that holds no journal.
    var isCorruptOnDisk = false
    var backup: BrightnessJournal?
    var setAsideFails = false
    private(set) var setAsideCount = 0
    var exists: Bool { stored != nil || isCorruptOnDisk }
    var isCorrupt: Bool { isCorruptOnDisk }

    func load() -> BrightnessJournal? { isUnreadable || isCorruptOnDisk ? nil : stored }

    func loadBackup() -> BrightnessJournal? { backup }

    func setAside() throws {
        if setAsideFails { throw CocoaError(.fileWriteNoPermission) }
        setAsideCount += 1
        isCorruptOnDisk = false
        stored = nil
    }

    func save(_ journal: BrightnessJournal) throws {
        if saveFails { throw CocoaError(.fileWriteOutOfSpace) }
        log.events.append("save \(journal.displays.count)")
        stored = journal.displays.isEmpty ? nil : journal
        if !journal.displays.isEmpty { backup = journal }
    }
}

/// The agent as the app sees it: the real rules, without XPC and launchd. Tests kill,
/// stop and disable it.
final class FakeGuardian: BrightnessGuarding {
    var isEnabled = true
    var onLost: () -> Void = {}
    /// The connection is refused or the program can't start.
    var isUnreachable = false
    /// SIGSTOP: messages arrive nowhere, and the connection stays.
    var isStopped = false {
        didSet { if isStopped { time.suspend(tag) } else { time.resume(tag) } }
    }
    private(set) var exits = 0
    private(set) var core: BrightnessAgentCore?
    private let journal: BrightnessJournalStoring
    private let displays: BrightnessControlling
    private let time: ManualTime
    private let tag = "agent"
    private var connection: Int?
    private static var connections = 0

    init(_ displays: BrightnessControlling, journal: BrightnessJournalStoring, time: ManualTime) {
        (self.displays, self.journal, self.time) = (displays, journal, time)
    }

    /// What launchd does.
    func launch() {
        let core = BrightnessAgentCore(
            journal: journal,
            control: displays,
            clock: { [time] in time.now },
            schedule: { [time, tag] delay, work in time.schedule(delay, tag: tag, work) }
        )
        core.onIdle = { [unowned self] in
            exits += 1
            end()
        }
        self.core = core
        core.start()
    }

    private func end() {
        core = nil
        time.removeAll(tagged: tag)
    }

    /// SIGKILL. launchd starts it again a second later.
    func kill(respawns: Bool = true) {
        isStopped = false
        lateReplies = []  // they die with it
        end()
        if respawns { time.schedule(1, tag: "launchd") { [self] in if core == nil { launch() } } }
        if connection != nil { tellApp() }
    }

    /// A stopped app hears of it when it goes on.
    var isAppStopped = false {
        didSet { if !isAppStopped, hasNews { tellApp() } }
    }
    private var hasNews = false

    private func tellApp() {
        hasNews = isAppStopped
        if !isAppStopped { onLost() }
    }

    /// The app's end of the connection closes, whatever happened to the app.
    func appIsGone() {
        onLost = {}
        isAppStopped = false
        if let connection { core?.disconnected(connection) }
        connection = nil
    }

    /// A second app talks to the same agent.
    func sameAgent(as other: FakeGuardian) { core = other.core }

    private func reach() -> (BrightnessAgentCore, Int)? {
        guard !isUnreachable else { return nil }
        if core == nil { launch() }
        guard let core else { return nil }
        if connection == nil {
            Self.connections += 1
            connection = Self.connections
        }
        let id = connection ?? 0
        core.connected(id)
        return (core, id)
    }

    func arm(owner: String, generation: Int, displays: [DimmedDisplay], reply: @escaping (BrightnessClaim) -> Void) {
        if isStopped { return }
        guard let (core, id) = reach() else { return reply(.unreachable) }
        let isHeld = core.arm(owner: owner, generation: generation, displays: displays, by: id)
        lateReplies.append { reply(isHeld ? .held : .refused) }
        if !repliesLate { deliverReply() }
    }

    /// XPC takes its time.
    var repliesLate = false
    private var lateReplies: [() -> Void] = []

    func deliverReply() {
        if !lateReplies.isEmpty { lateReplies.removeFirst()() }
    }

    func renew(owner: String, generation: Int, reply: @escaping (Bool) -> Void) {
        if isStopped { return }
        guard let (core, id) = reach() else { return reply(false) }
        reply(core.renew(owner: owner, generation: generation, by: id))
    }

    func release(owner: String) {
        guard let connection else { return }
        self.connection = nil
        core?.release(owner: owner, by: connection)
        core?.disconnected(connection)
    }

    func recover() {
        guard reach() != nil else { return }
        release(owner: "")
    }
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
