import Foundation
import os.log

/// Seam over `SMAppService.agent`; the live implementation lives in `DisplayDimmingAdapters`.
protocol AgentRegistering {
    var status: BrightnessAgentStatus { get }
    func register() throws
    func unregister(_ completion: @escaping () -> Void)
}

enum BrightnessAgentStatus {
    case enabled
    /// The user turned it off in System Settings › General › Login Items.
    case disabledByUser
    case notRegistered
}

/// Has the agent registered while it is wanted. The app only ever wants it, once dimming
/// is used (see `DisplayDimming`); `sync(wanted: false)` waits for the journal to empty.
final class BrightnessAgentRegistrar {
    static let checkInterval: TimeInterval = 0.5
    /// A minute of retries, and some. An entry left after that is for an absent monitor;
    /// the app looks after it itself when there is no agent.
    static let maxChecks = 180

    private let service: AgentRegistering
    private let isRestored: () -> Bool
    private let wait: Rescheduler
    private let log = Logger(subsystem: "com.opencaffeine", category: "dimming")
    private var isWanted = false
    private var hasRepaired = false

    init(service: AgentRegistering, isRestored: @escaping () -> Bool, schedule: @escaping Rescheduler.Scheduler) {
        self.service = service
        self.isRestored = isRestored
        wait = Rescheduler(schedule)
    }

    /// Call at launch and when the switch changes.
    func sync(wanted: Bool) {
        isWanted = wanted
        wait.cancel()
        if wanted {
            if service.status == .notRegistered { register() }
        } else if service.status != .notRegistered {
            unregisterOnceRestored(checksLeft: Self.maxChecks)
        }
    }

    /// The agent counts as enabled but can't be reached. That can happen when the app was
    /// replaced by another version, and registering anew helps. Once per launch: if it
    /// doesn't help, it never will.
    func repair() {
        guard isWanted, !hasRepaired, service.status == .enabled else { return }
        hasRepaired = true
        // Registering anew without unregistering first: macOS may leave an agent that was
        // unregistered and registered again disabled until the user allows it.
        log.notice("The brightness guard can't be reached; registering it again")
        register()
    }

    private func register() {
        do {
            try service.register()
        } catch {
            log.error("Brightness guard not registered: \(String(describing: error), privacy: .public)")
        }
    }

    private func unregisterOnceRestored(checksLeft: Int) {
        guard !isRestored(), checksLeft > 0 else {
            // "Dim Now" may want it again before the unregistering is done.
            return service.unregister { [weak self] in
                guard let self, isWanted, service.status == .notRegistered else { return }
                register()
            }
        }
        wait.after(Self.checkInterval) { [weak self] in self?.unregisterOnceRestored(checksLeft: checksLeft - 1) }
    }
}
