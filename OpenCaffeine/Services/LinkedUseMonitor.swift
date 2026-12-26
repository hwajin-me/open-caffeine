import Foundation

/// How long the devices Universal Control links to this Mac have been unused.
enum LinkedUse: Equatable {
    case notLinked
    /// Asked; look again in a moment.
    case pending
    case idle(TimeInterval)
}

/// What two copies of the app tell each other: a kind, and how long the sender's Mac
/// has been unused. No clock times, as the Macs' clocks differ.
struct LinkMessage: Equatable {
    enum Kind: UInt8 {
        /// Please answer.
        case ask = 0
        case answer
        /// Please say `used` at the next input: my displays go dark now.
        case watch
        case used
    }

    private static let magic: [UInt8] = Array("OCUC".utf8) + [1]  // the version last
    static let size = 10

    var kind: Kind
    var idle: TimeInterval

    var data: Data {
        let milliseconds = idle.isNaN ? 0 : UInt32(min(max(idle, 0) * 1000, Double(UInt32.max)))
        let bytes = (0..<4).map { UInt8(truncatingIfNeeded: milliseconds >> (24 - 8 * UInt32($0))) }
        return Data(Self.magic + [kind.rawValue] + bytes)
    }

    init(kind: Kind, idle: TimeInterval) {
        self.kind = kind
        self.idle = idle
    }

    init?(_ data: Data) {
        guard data.count == Self.size else { return nil }
        let bytes = [UInt8](data)
        guard bytes.starts(with: Self.magic), let kind = Kind(rawValue: bytes[5])
        else { return nil }
        self.kind = kind
        idle = Double(bytes[6...].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) / 1000
    }
}

/// Seam over Universal Control's connections and the socket between the apps. The live
/// implementation is `UniversalControlLink`.
protocol DeviceLinking: AnyObject {
    /// The linked devices' addresses; empty while there is no link.
    func peers() -> Set<String>
    func send(_ data: Data, to peer: String)
    /// Bytes Universal Control exchanged so far; `nil` if that can't be told. Calls back
    /// on the main thread.
    func traffic(_ completion: @escaping (UInt64?) -> Void)
}

/// Tells whether the devices linked by Universal Control are in use, so that displays
/// dim only once all are idle.
///
/// The app on the other Mac is asked, but only when this Mac's displays are about to
/// dim. Going dark, this Mac asks to be told about the next input there, so nothing is
/// sent while both are dark. A device that doesn't answer (an iPad, a Mac without the
/// app or with the setting off) counts as used while Universal Control sends anything.
final class LinkedUseMonitor {
    static let answerTime: TimeInterval = 0.7
    static let tries = 3
    /// How long an answer holds, for the look that asked for it.
    static let freshness: TimeInterval = 3
    /// How often to look at this Mac's own input for a dark Mac that wants to know.
    static let watchInterval: TimeInterval = 1
    /// Stop watching a disconnected Mac without scanning its sockets every second.
    static let watchLinkInterval: TimeInterval = 30
    /// The longest from one Mac's answer until the asking Mac goes dark: another device
    /// may not answer, and reading the traffic takes a while.
    static let askMemory: TimeInterval = 15

    /// A linked Mac was used after it was asked to watch.
    var onUse: () -> Void = {}

    private let isEnabled: () -> Bool
    private let ownIdle: () -> TimeInterval
    private let clock: () -> TimeInterval
    private let link: DeviceLinking
    private let retry: Rescheduler
    private let watch: Rescheduler
    private let repeats: Rescheduler

    private var askedPeers: Set<String> = []
    private var waiting: Set<String> = []
    private var isAsking = false
    /// Tells a late traffic reading that its question is over.
    private var question = 0
    private var lastUse: TimeInterval = -.infinity
    private var answeredAt: TimeInterval?
    private var lastTraffic: UInt64?
    private var trafficMovedAt: TimeInterval = -.infinity
    /// When a look last found a link.
    private var linkedAt: TimeInterval?
    private var unlinkedAt: TimeInterval = -.infinity
    private var watchedSince: TimeInterval?
    private var watchers: Set<String> = []
    private var checkWatchersAt: TimeInterval = 0
    private var askedAt: [String: TimeInterval] = [:]

    init(
        isEnabled: @escaping () -> Bool,
        ownIdle: @escaping () -> TimeInterval,
        clock: @escaping () -> TimeInterval,
        link: DeviceLinking,
        schedule: @escaping Rescheduler.Scheduler
    ) {
        self.isEnabled = isEnabled
        self.ownIdle = ownIdle
        self.clock = clock
        self.link = link
        retry = Rescheduler(schedule)
        watch = Rescheduler(schedule)
        repeats = Rescheduler(schedule)
    }

    /// Asks when nothing recent is known: then `.pending` until all have answered.
    /// - Parameter delay: Idle time after which the displays dim.
    func look(delay: TimeInterval) -> LinkedUse {
        guard isEnabled() else {
            reset()
            return .notLinked
        }
        let peers = link.peers()
        guard !peers.isEmpty else { return lookWithoutLink(delay: delay) }
        linkedAt = clock()
        unlinkedAt = -.infinity
        // Answers and traffic samples cover only the devices that were asked.
        if peers != askedPeers {
            askedPeers = peers
            answeredAt = nil
            lastTraffic = nil
            isAsking = false
        }
        if isAsking { return .pending }
        if let answeredAt, clock() - answeredAt < Self.freshness { return .idle(clock() - lastUse) }
        isAsking = true
        question += 1
        waiting = peers
        ask(triesLeft: Self.tries)
        return .pending
    }

    /// The displays go dark: have the linked Macs say when they are used.
    func watchPeers() {
        guard isEnabled() else { return }
        tellPeers(.watch, times: Self.tries)
    }

    func received(_ data: Data, from peer: String) {
        guard isEnabled(), let message = LinkMessage(data) else { return }
        let peers = link.peers()
        guard peers.contains(peer) else { return }
        let now = clock()
        lastUse = max(lastUse, now - message.idle)
        switch message.kind {
        case .ask:
            // A second Mac asking later must not hide input since the first Mac's answer.
            askedAt = askedAt.filter { peers.contains($0.key) && now - $0.value < Self.askMemory }
            askedAt[peer] = now
            send(.answer, to: [peer])
        case .answer: break
        case .watch: beginWatch(for: peer)
        case .used:
            answeredAt = nil  // an earlier answer is out of date
            onUse()
        }
        if isAsking, waiting.remove(peer) != nil, waiting.isEmpty { finish() }
    }

    /// The setting was switched off.
    func reset() {
        retry.cancel()
        watch.cancel()
        repeats.cancel()
        question += 1
        isAsking = false
        askedPeers = []
        waiting = []
        answeredAt = nil
        lastUse = -.infinity
        lastTraffic = nil
        linkedAt = nil
        askedAt = [:]
        unlinkedAt = -.infinity
        watchedSince = nil
        watchers = []
    }

    /// A link may drop for a moment, so its end counts as use: the full delay from there.
    /// Not if it was last seen longer ago, before this Mac itself was used.
    private func lookWithoutLink(delay: TimeInterval) -> LinkedUse {
        if let seen = linkedAt {
            linkedAt = nil
            retry.cancel()
            question += 1
            isAsking = false
            askedPeers = []
            waiting = []
            answeredAt = nil
            if clock() - seen <= delay + Self.askMemory { unlinkedAt = clock() }
        }
        return unlinkedAt.isFinite ? .idle(clock() - unlinkedAt) : .notLinked
    }

    private func ask(triesLeft: Int) {
        guard triesLeft > 0 else { return readTraffic() }
        send(.ask, to: waiting)
        retry.after(Self.answerTime) { [weak self] in self?.ask(triesLeft: triesLeft - 1) }
    }

    /// Someone didn't answer. The first reading has nothing to compare with, so it
    /// counts as use, as does one that failed.
    private func readTraffic() {
        let asked = question
        link.traffic { [weak self] bytes in
            guard let self, question == asked, isAsking else { return }
            if bytes == nil || bytes != lastTraffic { trafficMovedAt = clock() }
            lastTraffic = bytes
            lastUse = max(lastUse, trafficMovedAt)
            finish()
        }
    }

    private func finish() {
        retry.cancel()
        isAsking = false
        answeredAt = clock()
    }

    private func beginWatch(for peer: String) {
        watchers.insert(peer)
        let now = clock()
        let asked = askedAt[peer] ?? -.infinity
        let since = now - asked < Self.askMemory ? asked : now
        if let watchedSince, watchedSince <= since { return }
        watchedSince = since
        checkWatchersAt = now + Self.watchLinkInterval
        checkOwnInput()
    }

    private func checkOwnInput() {
        guard let watchedSince else { return }
        if clock() >= checkWatchersAt {
            watchers.formIntersection(link.peers())
            guard !watchers.isEmpty else {
                self.watchedSince = nil
                return
            }
            checkWatchersAt = clock() + Self.watchLinkInterval
        }
        if clock() - ownIdle() > watchedSince {
            self.watchedSince = nil
            watchers = []
            return tellPeers(.used, times: Self.tries)
        }
        watch.after(Self.watchInterval) { [weak self] in self?.checkOwnInput() }
    }

    /// Messages can get lost, and hearing one twice does no harm.
    private func tellPeers(_ kind: LinkMessage.Kind, times: Int) {
        let peers = link.peers()
        guard !peers.isEmpty else { return }
        send(kind, to: peers)
        guard times > 1 else { return }
        repeats.after(Self.answerTime) { [weak self] in self?.tellPeers(kind, times: times - 1) }
    }

    private func send(_ kind: LinkMessage.Kind, to peers: Set<String>) {
        let data = LinkMessage(kind: kind, idle: ownIdle()).data
        for peer in peers { link.send(data, to: peer) }
    }
}
