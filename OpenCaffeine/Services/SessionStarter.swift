import Foundation
import os.log

/// Seam over "show the user a message they have to dismiss". The live
/// implementation lives in `SystemAdapters`.
protocol UserAlerting {
    func showAlert(title: String, message: String)
}

/// The one way to start a session on the user's behalf: a failure is shown, not
/// swallowed, so nobody walks away from a Mac that isn't being kept awake.
struct SessionStarter {
    private let session: CaffeineSession
    private let alert: UserAlerting
    private let log = Logger(subsystem: "com.opencaffeine", category: "session")

    init(session: CaffeineSession, alert: UserAlerting) {
        self.session = session
        self.alert = alert
    }

    /// Starts a session, or switches a running one to `duration`.
    /// - Returns: whether that worked. If not, the user has been told.
    @discardableResult
    func start(_ duration: CaffeineDuration, elapsed: TimeInterval = 0) -> Bool {
        guard !session.removalInProgress else { return false }
        do {
            try session.start(duration, elapsed: elapsed)
            return true
        } catch {
            log.error("Session start failed: \(String(describing: error), privacy: .public)")
            if session.state.isActive {
                alert.showAlert(
                    title: "Couldn't change the session",
                    message: "macOS refused the request. Your current session keeps running unchanged."
                )
            } else {
                alert.showAlert(
                    title: "Couldn't keep your Mac awake",
                    message: "macOS refused the request, so no session is running. Try again in a moment."
                )
            }
            return false
        }
    }
}
