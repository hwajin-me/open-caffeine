@testable import OpenCaffeine

/// Records alerts instead of showing them.
final class MockUserAlerter: UserAlerting {
    private(set) var titles: [String] = []
    private(set) var messages: [String] = []

    func showAlert(title: String, message: String) {
        titles.append(title)
        messages.append(message)
    }
}

/// Records notifications; the permission prompt waits for `answer(_:)`.
final class MockUserNotifier: UserNotifying {
    var currentPermission = NotificationPermission.allowed
    private(set) var prompts = 0
    private(set) var posts: [(title: String, body: String)] = []
    private var pending: [(Bool) -> Void] = []

    func permission(_ completion: @escaping (NotificationPermission) -> Void) {
        completion(currentPermission)
    }

    func requestPermission(_ completion: @escaping (Bool) -> Void) {
        prompts += 1
        pending.append(completion)
    }

    func post(title: String, body: String) {
        posts.append((title, body))
    }

    func answer(_ allowed: Bool) {
        currentPermission = allowed ? .allowed : .denied
        let completions = pending
        pending = []
        completions.forEach { $0(allowed) }
    }
}
