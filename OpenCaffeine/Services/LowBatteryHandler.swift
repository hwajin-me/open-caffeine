/// Whether the user lets the app show notifications.
enum NotificationPermission {
    case notAsked
    case allowed
    case denied
}

/// Seam over Notification Center; the live implementation lives in `SystemAdapters`.
/// Completions run on the main queue.
protocol UserNotifying {
    func permission(_ completion: @escaping (NotificationPermission) -> Void)
    /// Shows the system's permission prompt; `completion` gets the answer.
    func requestPermission(_ completion: @escaping (Bool) -> Void)
    func post(title: String, body: String)
}

/// Ends the session when the battery runs low, and says so.
///
/// Permission for notifications is asked for when the user sets a battery limit, or
/// else the first time there is something to say — never because the app opened.
final class LowBatteryHandler {
    private static let endedTitle = "Your Mac can sleep again"

    private let session: CaffeineSession
    private let notifier: UserNotifying
    private let alert: UserAlerting
    /// Waiting for the one permission request on its way.
    private var waiting: [(Bool) -> Void] = []

    init(session: CaffeineSession, notifier: UserNotifying, alert: UserAlerting) {
        self.session = session
        self.notifier = notifier
        self.alert = alert
    }

    func limitWasSet() {
        askIfNeeded { _ in }
    }

    /// Battery readings keep coming while it is low; only an ended session is news.
    func batteryIsLow(_ battery: LowBattery) {
        guard session.state.isActive else { return }
        session.stop(reason: .lowBattery)
        if battery.justStarted {
            explainRefusedStart(battery)
        } else if battery.limitCameFromAnotherMac {
            postIfAllowed(title: Self.endedTitle, body: "The session ended. \(battery.summary)")
        } else {
            askIfNeeded { [notifier] allowed in
                guard allowed else { return }
                notifier.post(title: Self.endedTitle, body: "The session ended. \(battery.summary)")
            }
        }
    }

    /// The session wanted at launch was not started. Nobody is waiting for it, so
    /// this neither asks for permission nor interrupts with an alert.
    func launchSessionSkipped(_ battery: LowBattery) {
        postIfAllowed(title: "No session was started", body: battery.summary)
    }

    /// Without asking for permission.
    private func postIfAllowed(title: String, body: String) {
        notifier.permission { [notifier] permission in
            guard permission == .allowed else { return }
            notifier.post(title: title, body: body)
        }
    }

    /// The user just asked for this session and is looking at the result, so it must be
    /// explained now: by an alert when a notification wouldn't be shown.
    private func explainRefusedStart(_ battery: LowBattery) {
        let title = "Battery too low to keep your Mac awake"
        let message = "\(battery.summary) Plug in your Mac, or lower the limit in Settings."
        notifier.permission { [notifier, alert] permission in
            if permission == .allowed {
                notifier.post(title: title, body: message)
            } else {
                alert.showAlert(title: title, message: message)
            }
        }
    }

    /// Raising the limit above the charge both sets a limit and ends a session: ask once.
    private func askIfNeeded(_ completion: @escaping (Bool) -> Void) {
        waiting.append(completion)
        guard waiting.count == 1 else { return }
        notifier.permission { [self] permission in
            if permission == .notAsked {
                notifier.requestPermission(finishAsking)
            } else {
                finishAsking(permission == .allowed)
            }
        }
    }

    private func finishAsking(_ allowed: Bool) {
        let completions = waiting
        waiting = []
        completions.forEach { $0(allowed) }
    }
}
