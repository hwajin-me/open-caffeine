import Foundation
import os.log

/// Talks to `OpenCaffeineBrightnessGuard`. The connection is open only while the agent is
/// needed: an agent without clients exits.
final class BrightnessAgentClient: BrightnessGuarding {
    var onLost: () -> Void = {}
    var isEnabled: Bool { enabled() }

    private let enabled: () -> Bool
    private let connect: () -> NSXPCConnection?
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")
    private var connection: NSXPCConnection?
    /// Counts claims, so a recovery doesn't close a connection a claim has used since.
    private var claims = 0

    /// - Parameter connect: A new connection, pinned to the agent's signature; `nil` if
    ///   this build has no team to pin it to.
    init(enabled: @escaping () -> Bool, connect: @escaping () -> NSXPCConnection?) {
        self.enabled = enabled
        self.connect = connect
    }

    func arm(owner: String, generation: Int, displays: [DimmedDisplay], reply: @escaping (BrightnessClaim) -> Void) {
        claims += 1
        let data = (try? JSONEncoder().encode(displays)) ?? Data()
        call({ reply($0.map { $0 ? .held : .refused } ?? .unreachable) }, {
            $0.arm(owner: owner, generation: generation, displays: data, withReply: $1)
        })
    }

    func renew(owner: String, generation: Int, reply: @escaping (Bool) -> Void) {
        call({ reply($0 ?? false) }, { $0.renew(owner: owner, generation: generation, withReply: $1) })
    }

    func release(owner: String) {
        guard let connection else { return }
        self.connection = nil  // what happens to it now is no loss
        (connection.remoteObjectProxy as? BrightnessAgentProtocol)?.release(owner: owner)
        connection.scheduleSendBarrierBlock { connection.invalidate() }
    }

    /// launchd starts the agent for the message, and starting makes it read the journal.
    /// Closing the connection afterwards would end a lease taken on it meanwhile.
    func recover() {
        let claimsBefore = claims
        renew(owner: "", generation: 0) { [weak self] _ in
            guard let self, claims == claimsBefore else { return }
            release(owner: "")
        }
    }

    /// `reply` gets `nil` if the agent can't be reached.
    private func call(
        _ reply: @escaping (Bool?) -> Void, _ message: (BrightnessAgentProtocol, @escaping (Bool) -> Void) -> Void
    ) {
        let answer: (Bool?) -> Void = { answer in DispatchQueue.main.async { reply(answer) } }
        let proxy = openConnection()?.remoteObjectProxyWithErrorHandler { [log] error in
            log.error("Brightness guard: \(String(describing: error), privacy: .public)")
            answer(nil)
        }
        guard let agent = proxy as? BrightnessAgentProtocol else { return answer(nil) }
        message(agent) { answer($0) }
    }

    private func openConnection() -> NSXPCConnection? {
        if let connection { return connection }
        guard let new = connect() else { return nil }
        new.remoteObjectInterface = NSXPCInterface(with: BrightnessAgentProtocol.self)
        let lost: (Bool) -> Void = { [weak self, weak new] isOver in
            DispatchQueue.main.async {
                guard let self, let new, self.connection === new else { return }
                if isOver { self.connection = nil }
                self.onLost()
            }
        }
        new.interruptionHandler = { lost(false) }
        new.invalidationHandler = { lost(true) }
        new.resume()
        connection = new
        return new
    }
}
