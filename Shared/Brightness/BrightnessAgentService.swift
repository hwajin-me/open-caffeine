import Foundation

/// Connects `BrightnessAgentCore` to XPC, on the main queue.
final class BrightnessAgentService: NSObject, NSXPCListenerDelegate {
    private let core: BrightnessAgentCore
    private let trust: (NSXPCConnection) -> Bool
    private let lock = NSLock()
    private var lastID = 0

    /// - Parameter trust: Pins the connection to the peers it accepts; `false` refuses it.
    init(core: BrightnessAgentCore, trust: @escaping (NSXPCConnection) -> Bool) {
        self.core = core
        self.trust = trust
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard trust(connection) else { return false }
        let id = lock.withLock {
            lastID += 1
            return lastID
        }
        connection.exportedInterface = NSXPCInterface(with: BrightnessAgentProtocol.self)
        connection.exportedObject = Client(id: id, core: core)
        connection.invalidationHandler = { [core] in
            DispatchQueue.main.async { core.disconnected(id) }
        }
        DispatchQueue.main.async { [core] in core.connected(id) }
        connection.resume()
        return true
    }

    private final class Client: NSObject, BrightnessAgentProtocol {
        private let id: Int
        private let core: BrightnessAgentCore

        init(id: Int, core: BrightnessAgentCore) {
            self.id = id
            self.core = core
        }

        func arm(owner: String, generation: Int, displays: Data, withReply reply: @escaping (Bool) -> Void) {
            let displays = try? JSONDecoder().decode([DimmedDisplay].self, from: displays)
            DispatchQueue.main.async { [self] in
                reply(displays.map { core.arm(owner: owner, generation: generation, displays: $0, by: id) } ?? false)
            }
        }

        func renew(owner: String, generation: Int, withReply reply: @escaping (Bool) -> Void) {
            DispatchQueue.main.async { [self] in reply(core.renew(owner: owner, generation: generation, by: id)) }
        }

        func release(owner: String) {
            DispatchQueue.main.async { [self] in core.release(owner: owner, by: id) }
        }
    }
}
