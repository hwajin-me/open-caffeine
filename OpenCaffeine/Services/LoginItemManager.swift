import Foundation
import os.log
import ServiceManagement

enum LoginItemState {
    case notRegistered
    /// Registered, but switched off or not yet allowed in System Settings › Login Items.
    case waitingForApproval
    case enabled
}

/// Seam over `SMAppService` so the enable/disable logic is unit-testable.
/// The live `SMAppService` conformance lives in `SystemAdapters`.
protocol LoginItemControlling {
    var state: LoginItemState { get }
    func register() throws
    func unregister() throws
}

@MainActor
final class LoginItemManager {
    private let log = Logger(subsystem: "com.opencaffeine", category: "loginitem")
    private let service: LoginItemControlling

    init(service: LoginItemControlling = SMAppService.mainApp) {
        self.service = service
    }

    var needsApproval: Bool { service.state == .waitingForApproval }

    /// - Returns: whether the login item is now as wanted. One that still waits for
    ///   the user's approval counts as registered.
    @discardableResult
    func sync(enabled: Bool) -> Bool {
        do {
            if enabled, service.state == .notRegistered {
                try service.register()
                log.notice("Registered as login item")
            } else if !enabled, service.state != .notRegistered {
                try service.unregister()
                log.notice("Unregistered login item")
            }
        } catch {
            log.error("Login item update failed: \(String(describing: error), privacy: .public)")
        }
        // Not whether it threw: registering throws when the user has to approve it first.
        return (service.state != .notRegistered) == enabled
    }
}
