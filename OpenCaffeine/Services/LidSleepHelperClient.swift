import Foundation
import os.log
import ServiceManagement

/// Registers the root helper with launchd and talks to it over XPC. A thin shell
/// over SMAppService and NSXPCConnection (excluded from the coverage gate); the
/// decisions live in `LidSleepController`.
final class LidSleepHelperClient: SleepDisabling {
    enum Registration {
        case approved
        case needsApproval
        case failed
    }

    /// The helper crashed; launchd restarts it, but what it holds is unknown.
    var onInterrupted: (() -> Void)?
    /// The helper can't be reached anymore (unregistered or refused).
    var onInvalidated: (() -> Void)?

    private let service = SMAppService.daemon(plistName: LidSleepHelper.plistName)
    private let log = Logger(subsystem: "com.opencaffeine", category: "lid")
    /// Kept open while the app runs: when it closes, the helper puts sleep back.
    private var connection: NSXPCConnection?

    var isApproved: Bool { service.status == .enabled }

    // Main-queue state. Do not launch overlapping uninstall/register/retry loops.
    private(set) var isRegistering = false
    private var registrationFailed = false
    var isRemoving = false

    /// For Settings › Maintenance › Lid helper.
    var state: LidHelperState {
        if isRegistering { return .installing }
        return switch service.status {
        case .enabled: .installed
        case .requiresApproval: .needsApproval
        default: registrationFailed ? .failed : .notInstalled
        }
    }

    /// Registers the helper on first use and says whether the user still has to
    /// allow it in System Settings.
    func register() -> Registration {
        if service.status == .enabled { return .approved }
        do {
            try service.register()
        } catch {
            // Registering an item that still awaits approval also throws; the status says which.
            log.notice("Helper registration: \(String(describing: error), privacy: .public)")
        }
        switch service.status {
        case .enabled: return .approved
        case .requiresApproval: return .needsApproval
        default:
            log.error("Helper could not be registered (status \(self.service.status.rawValue))")
            return .failed
        }
    }

    func openApprovalSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func setSleepDisabled(_ disabled: Bool, completion: @escaping (Bool) -> Void) {
        request(completion) { $0.setSleepDisabled(disabled, withReply: $1) }
    }

    /// - Parameter isNew: Helpers before 1.6 don't know this request and drop the connection.
    private func request(
        isNew: Bool = false,
        _ completion: @escaping (Bool) -> Void,
        _ send: (LidSleepHelperProtocol, @escaping (Bool) -> Void) -> Void
    ) {
        let finish: (Bool) -> Void = { accepted in DispatchQueue.main.async { completion(accepted) } }
        let proxy = openConnection().remoteObjectProxyWithErrorHandler { [weak self, log] error in
            log.error("Helper XPC error: \(String(describing: error), privacy: .public)")
            let error = error as NSError
            let isStale = error.code == NSXPCConnectionCodeSigningRequirementFailure
                || (isNew && error.code == NSXPCConnectionInterrupted)
            if error.domain == NSCocoaErrorDomain, isStale {
                DispatchQueue.main.async { self?.replaceStaleHelper() }
            }
            finish(false)
        }
        guard let helper = proxy as? LidSleepHelperProtocol else { return finish(false) }
        send(helper, finish)
    }

    /// Whether the helper saved it; see `LoggedOutKeeper`.
    func setStaysAwakeLoggedOut(_ enabled: Bool, completion: @escaping (Bool) -> Void) {
        request(isNew: true, completion) { $0.setStaysAwakeLoggedOut(enabled, withReply: $1) }
    }

    /// Whether the helper applied it; see `ScreenShareRelock`.
    func setNoRelockAfterScreenSharing(_ enabled: Bool, completion: @escaping (Bool) -> Void) {
        request(isNew: true, completion) { $0.setNoRelockAfterScreenSharing(enabled, withReply: $1) }
    }

    func forgetLoggedOutUsers(completion: @escaping (Bool) -> Void) {
        request(completion) { $0.forgetLoggedOutUsers(withReply: $1) }
    }

    func recover(reregister: Bool) {
        // A refresh can immediately open a replacement. Retire the old connection first.
        if let old = connection {
            connection = nil
            old.invalidate()
            onInvalidated?()
        }
        guard reregister else { return }
        // launchd keeps the program path from when the helper was registered;
        // registering from this copy of the app points it here again.
        registerInBackground(unregisteringFirst: true)
    }

    /// Off the main queue: launchd may take its time stopping and starting the job; a
    /// request sent meanwhile fails or times out and is retried with backoff. Right
    /// after an unregister, launchd can refuse the register ("Operation not permitted"),
    /// so it is tried again for about half a minute. The approval poller notices once
    /// it went through.
    func registerInBackground(unregisteringFirst: Bool = false) {
        guard !isRegistering, !isRemoving else { return }
        isRegistering = true
        DispatchQueue.global(qos: .utility).async { [self] in
            if unregisteringFirst {
                do {
                    try service.unregister()
                } catch {
                    let message = String(describing: error)
                    log.error("Helper unregister before re-registering failed: \(message, privacy: .public)")
                }
            }
            var result = register()
            for delay: TimeInterval in [1, 2, 4, 8, 16] where result == .failed {
                Thread.sleep(forTimeInterval: delay)
                result = register()
            }
            log.notice("Helper registered: \(String(describing: result), privacy: .public)")
            let failed = result == .failed
            DispatchQueue.main.async { [self] in
                registrationFailed = failed
                isRegistering = false
            }
        }
    }

    func registerIfNeeded(enabled: Bool) {
        if enabled, isUnregistered { registerInBackground() }
    }

    /// Whether the helper isn't registered at all (not merely awaiting approval).
    var isUnregistered: Bool { service.status == .notRegistered || service.status == .notFound }

    /// The helper still running is from the app copy this one replaced (an update kept
    /// it alive to hold sleep across the relaunch): its code on disk changed under it, so
    /// it fails the signature check, every request is refused, and it never exits while
    /// this app keeps asking. Registering again has launchd stop it (it puts sleep back)
    /// and start this copy's helper at the next request. Once per run. A replaced bundle
    /// that was moved rather than overwritten still passes the check; its helper then
    /// shows by dropping the connection at a request it doesn't know.
    private func replaceStaleHelper() {
        guard !replacedStaleHelper else { return }
        replacedStaleHelper = true
        log.notice("The running helper is from a replaced copy of the app; replacing it")
        recover(reregister: true)
    }

    private var replacedStaleHelper = false

    /// Only if there is a connection: without one the helper holds nothing for this app.
    func expectRelaunch() {
        (connection?.remoteObjectProxy as? LidSleepHelperProtocol)?.expectRelaunch()
    }

    func unregister() throws {
        guard service.status != .notRegistered, service.status != .notFound else { return }
        try service.unregister()
    }

    private func openConnection() -> NSXPCConnection {
        if let connection { return connection }
        let connection = NSXPCConnection(machServiceName: LidSleepHelper.label, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: LidSleepHelperProtocol.self)
        if let requirement = LidSleepHelper.requirement(forPeer: LidSleepHelper.label) {
            connection.setCodeSigningRequirement(requirement)
        }
        connection.interruptionHandler = { [weak self, weak connection] in
            DispatchQueue.main.async {
                guard let self, let connection, self.connection === connection else { return }
                self.onInterrupted?()
            }
        }
        connection.invalidationHandler = { [weak self, weak connection] in
            DispatchQueue.main.async {
                guard let self, let connection, self.connection === connection else { return }
                self.connection = nil
                self.onInvalidated?()
            }
        }
        connection.resume()
        self.connection = connection
        return connection
    }
}
