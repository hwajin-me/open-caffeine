import Foundation

@MainActor
final class HotKeyService {
    private let session: CaffeineSession
    private let settings: AppSettings
    private let starter: SessionStarter

    init(
        session: CaffeineSession,
        settings: AppSettings,
        starter: SessionStarter,
        register: (@escaping () -> Void) -> Void = registerToggleHotKey
    ) {
        self.session = session
        self.settings = settings
        self.starter = starter
        register { [weak self] in self?.toggle() }
    }

    func toggle() {
        if session.state.isActive {
            session.stop()
        } else {
            starter.start(settings.defaultDuration)
        }
    }
}
