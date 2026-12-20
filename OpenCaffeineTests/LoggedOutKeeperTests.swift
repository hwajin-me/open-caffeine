@testable import OpenCaffeine
import XCTest

/// "Stay awake while logged out", with the real helper rules on a fake `pmset`.
final class LoggedOutKeeperTests: XCTestCase {
    private var folder: URL!
    private var control: FakeSleepControl!
    private var core: SleepHelperCore!
    private var keeper: LoggedOutKeeper!
    private var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
    private var loggedIn = true
    private var pause: LidSleepPauseReason?
    private var time: TimeInterval = 0
    private var idleCalls = 0

    private var store: LoggedOutUsers { LoggedOutUsers(url: folder.appending(path: "Open Caffeine/users")) }

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        control = FakeSleepControl()
        start()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    /// A new helper process.
    private func start() {
        scheduled = []
        core = SleepHelperCore(control: control, retryInterval: 5, lidGrace: 5) { [unowned self] in
            scheduled.append(($0, $1))
        }
        keeper = LoggedOutKeeper(
            core: core, store: store, userExists: { $0 != 404 },
            someoneIsLoggedIn: { [unowned self] in loggedIn },
            pauseReason: { [unowned self] in pause },
            now: { [unowned self] in time }
        )
        core.staysResident = { [unowned self] in keeper.isOn }
        core.onHolderLost = { [unowned self] in keeper.holderLost() }
        core.onIdle = { [unowned self] in idleCalls += 1 }
    }

    private func logOut() {
        loggedIn = false
        keeper.evaluate()
    }

    func testDoesNothingUnlessTurnedOn() {
        logOut()
        XCTAssertEqual(control.calls, [])
        core.idleCheck()
        XCTAssertEqual(idleCalls, 1)
    }

    func testHoldsOnlyWhileNobodyIsLoggedIn() {
        XCTAssertTrue(keeper.set(true, for: 501))
        XCTAssertFalse(control.disabled)
        logOut()
        XCTAssertTrue(control.disabled)
    }

    /// The sleep this setting is for: the session ends with the app, the lid is shut.
    func testALogoutWithTheLidShutDoesNotSleepTheMac() {
        _ = keeper.set(true, for: 501)
        core.connectionOpened()
        _ = core.request(true, by: 1)
        core.connectionClosed(1)
        logOut()
        time = 1000
        keeper.evaluate()
        XCTAssertEqual(control.calls, ["writeMarker", "disable"], "no gap")
        XCTAssertTrue(control.disabled)
    }

    func testQuittingTheAppWithoutALogoutLetsGoSoonAfter() {
        _ = keeper.set(true, for: 501)
        core.connectionOpened()
        _ = core.request(true, by: 1)
        core.connectionClosed(1)
        time = 59
        keeper.evaluate()
        XCTAssertTrue(control.disabled)
        time = 60
        keeper.evaluate()
        XCTAssertFalse(control.disabled)
        XCTAssertEqual(scheduled.map(\.delay), [5])
    }

    func testWithoutTheSettingAQuitReleasesAtOnce() {
        core.connectionOpened()
        _ = core.request(true, by: 1)
        core.connectionClosed(1)
        XCTAssertFalse(control.disabled)
    }

    func testForgetsDeletedAccounts() throws {
        try store.save([404])
        start()
        XCTAssertFalse(keeper.isOn)
    }

    func testHoldsOnAfterALoginUntilTheAppTookOver() {
        _ = keeper.set(true, for: 501)
        logOut()
        loggedIn = true
        keeper.evaluate()
        time = 59
        keeper.evaluate()
        XCTAssertTrue(control.disabled)
        core.connectionOpened()
        _ = core.request(true, by: 1)
        time = 60
        keeper.evaluate()
        XCTAssertTrue(control.disabled, "the app holds it now")
        _ = core.request(false, by: 1)
        XCTAssertFalse(control.disabled)
    }

    func testLetsGoAfterALoginWithoutTheApp() {
        _ = keeper.set(true, for: 501)
        logOut()
        loggedIn = true
        keeper.evaluate()
        time = 60
        keeper.evaluate()
        XCTAssertFalse(control.disabled)
    }

    func testALowBatteryOrAHotMacMaySleep() {
        _ = keeper.set(true, for: 501)
        logOut()
        pause = .tooHot
        keeper.evaluate()
        XCTAssertFalse(control.disabled)
        XCTAssertEqual(scheduled.map(\.delay), [5])
        scheduled.forEach { $0.work() }
        XCTAssertEqual(control.calls.last, "sleepIfLidIsClosed")
        pause = nil
        keeper.evaluate()
        XCTAssertTrue(control.disabled)
    }

    func testARestartedHelperRemembersAndStays() {
        _ = keeper.set(true, for: 501)
        loggedIn = false
        start()
        core.recover()
        keeper.evaluate()
        core.idleCheck()
        XCTAssertTrue(control.disabled)
        XCTAssertEqual(idleCalls, 0)
    }

    func testStaysForTheNextLogoutButNotAfterAnUpdate() {
        _ = keeper.set(true, for: 501)
        core.connectionOpened()
        core.connectionClosed(1)
        XCTAssertEqual(idleCalls, 0)
        core.connectionOpened()
        core.expectRelaunch(of: 2)
        core.connectionClosed(2)
        XCTAssertEqual(idleCalls, 1)
    }

    func testAReplacedHelperLeavesOnceItHoldsNothing() {
        _ = keeper.set(true, for: 501)
        logOut()
        core.wasReplacedOnDisk()
        XCTAssertEqual(idleCalls, 0)
        XCTAssertTrue(control.disabled)
        _ = core.request(false, by: LoggedOutKeeper.holder)
        scheduled.forEach { $0.work() }
        XCTAssertEqual(idleCalls, 1)
    }

    func testARefusedHoldIsTriedAgain() {
        _ = keeper.set(true, for: 501)
        control.disableWorks = false
        logOut()
        XCTAssertFalse(control.disabled)
        control.disableWorks = true
        control.calls = []
        keeper.evaluate()
        XCTAssertEqual(control.calls, [], "not right away")
        time = 60
        keeper.evaluate()
        XCTAssertTrue(control.disabled)
    }

    func testEachUserHasTheirOwnSwitch() {
        _ = keeper.set(true, for: 501)
        _ = keeper.set(true, for: 502)
        _ = keeper.set(false, for: 501)
        XCTAssertEqual(store.all, [502])
        logOut()
        XCTAssertTrue(control.disabled)
        _ = keeper.set(false, for: 502)
        XCTAssertFalse(control.disabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.deletingLastPathComponent().path))
    }

    func testADeletedAppLeavesNothingBehind() {
        _ = keeper.set(true, for: 501)
        logOut()
        XCTAssertTrue(keeper.forgetEveryone())
        core.appWasDeleted()
        XCTAssertFalse(control.disabled)
        XCTAssertEqual(store.all, [])
    }

    func testSaysWhenItCouldNotBeSaved() throws {
        try Data().write(to: folder)  // a file where the folder should go
        XCTAssertFalse(keeper.set(true, for: 501))
        XCTAssertFalse(keeper.isOn)
    }

    func testSaysWhenItCouldNotBeForgotten() throws {
        _ = keeper.set(true, for: 501)
        let parent = store.url.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent)
        XCTAssertFalse(keeper.forgetEveryone())
        XCTAssertFalse(keeper.isOn)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent)
    }

    func testAnUnreadableFileCountsAsOff() throws {
        try store.save([501])
        try Data("?".utf8).write(to: store.url)
        XCTAssertEqual(store.all, [])
    }
}
