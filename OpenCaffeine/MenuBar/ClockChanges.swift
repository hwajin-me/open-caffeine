import AppKit
import Combine

/// The moments a timer no longer matches the time of day: the Mac woke from sleep
/// (timers stand still while it sleeps) or the system clock was set.
enum ClockChanges {
    static func publisher(
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
        center: NotificationCenter = .default
    ) -> AnyPublisher<Void, Never> {
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: center.publisher(for: .NSSystemClockDidChange))
            .map { _ in }
            .receive(on: DispatchQueue.main)  // the clock notification can arrive on any thread
            .eraseToAnyPublisher()
    }
}
