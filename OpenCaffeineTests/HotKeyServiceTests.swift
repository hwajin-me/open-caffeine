@testable import OpenCaffeine
import XCTest

@MainActor
final class HotKeyServiceTests: XCTestCase {
    private let store = TestDefaults()

    private let alert = MockUserAlerter()

    override func tearDown() {
        store.remove()
        super.tearDown()
    }

    private func makeService(
        _ session: CaffeineSession,
        register: (@escaping () -> Void) -> Void
    ) -> HotKeyService {
        HotKeyService(
            session: session,
            settings: AppSettings(defaults: store.defaults),
            starter: SessionStarter(session: session, alert: alert),
            register: register
        )
    }

    /// Pressing the hot key and walking away must not leave the Mac free to sleep.
    func testAFailedStartIsShown() {
        let assertion = MockSleepAssertion()
        assertion.acquireError = NSError(domain: "test", code: 1)
        makeService(CaffeineSession(assertion: assertion)) { _ in }.toggle()
        XCTAssertEqual(alert.titles.count, 1)
    }

    func testToggleStartsSessionWhenIdle() {
        let session = CaffeineSession(assertion: MockSleepAssertion())
        let service = makeService(session) { _ in }
        service.toggle()
        XCTAssertTrue(session.state.isActive)
    }

    func testToggleStopsSessionWhenActive() throws {
        let session = CaffeineSession(assertion: MockSleepAssertion())
        try session.start(.minutes(30))
        let service = makeService(session) { _ in }
        service.toggle()
        XCTAssertFalse(session.state.isActive)
    }

    func testRegisteredHandlerTogglesSession() {
        var captured: (() -> Void)?
        let session = CaffeineSession(assertion: MockSleepAssertion())
        let service = makeService(session) { captured = $0 }
        withExtendedLifetime(service) {
            captured?()
            XCTAssertTrue(session.state.isActive)
        }
    }
}
