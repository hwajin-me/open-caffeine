import Combine
@testable import OpenCaffeine
import XCTest

final class AppSettingsTests: XCTestCase {
    private let store = TestDefaults()
    private var cancellables: Set<AnyCancellable> = []

    override func tearDown() {
        store.remove()
        cancellables.removeAll()
        super.tearDown()
    }

    func testDefaultsMatchSpec() {
        let settings = AppSettings(defaults: store.defaults)
        XCTAssertEqual(settings.iconStyleRaw, "macBook")
        XCTAssertFalse(settings.startAtLogin)
        XCTAssertFalse(settings.startSessionAtLaunch)
        XCTAssertFalse(settings.showIconInDock)
        XCTAssertFalse(settings.showInstructionMessage)
        XCTAssertTrue(settings.showCountdown)
        XCTAssertFalse(settings.hideCountdownSeconds)
        XCTAssertTrue(settings.keepDisplayAwake)
        XCTAssertFalse(settings.stayAwakeWithLidClosed)
        XCTAssertEqual(settings.appearanceModeRaw, "auto")
        XCTAssertTrue(settings.autoCheckUpdates)
        XCTAssertEqual(settings.updateChannelRaw, "stable")
        XCTAssertEqual(settings.defaultDurationSeconds, -1)
        XCTAssertEqual(settings.sleepBelowBatteryPercent, 0)
        XCTAssertFalse(settings.dimDisplaysWhenIdle)
        XCTAssertEqual(settings.dimDelay, .five)
    }

    func testScreenSaverPreventionOverridesDisplaySleepWithoutChangingProfile() {
        let settings = AppSettings(defaults: store.defaults)
        XCTAssertFalse(settings.preventScreenSaver)
        settings.keepDisplayAwake = false
        XCTAssertFalse(settings.requiresAwakeDisplay)
        let profile = settings.profileSettings
        settings.preventScreenSaver = true
        XCTAssertEqual(settings.profileSettings, profile)
        let reloaded = AppSettings(defaults: store.defaults)
        XCTAssertTrue(reloaded.requiresAwakeDisplay)
        XCTAssertFalse(reloaded.keepDisplayAwake)
        reloaded.preventScreenSaver = false
        XCTAssertFalse(reloaded.requiresAwakeDisplay)
        reloaded.keepDisplayAwake = true
        XCTAssertTrue(reloaded.requiresAwakeDisplay)
    }

    func testSessionTracksOnlyEffectiveDisplayChanges() throws {
        let settings = AppSettings(defaults: store.defaults)
        settings.keepDisplayAwake = false
        let api = FakePowerAssertionAPI()
        let assertion = SleepAssertion(kind: { SleepAssertionKind(keepDisplayAwake: settings.requiresAwakeDisplay) },
                                       api: api)
        let session = CaffeineSession(assertion: assertion)
        session.observeDisplayPreference(settings)
        try session.start(.forever)

        func drainChanges() {
            let done = expectation(description: "defaults bridge and preference observer")
            DispatchQueue.main.async { DispatchQueue.main.async { done.fulfill() } }
            wait(for: [done], timeout: 2)
        }

        settings.preventScreenSaver = true
        drainChanges()
        let display = SleepAssertionKind.displayAndSystem.ioKitAssertionTypes
        let system = SleepAssertionKind.systemOnly.ioKitAssertionTypes
        XCTAssertEqual(api.createdTypes, system + display)
        settings.profileSettings.keepDisplayAwake = true
        drainChanges()
        settings.preventScreenSaver = false
        drainChanges()
        XCTAssertEqual(api.createdTypes, system + display)
        settings.profileSettings.keepDisplayAwake = false
        drainChanges()
        XCTAssertEqual(api.createdTypes, system + display + system)
        session.stop()
        settings.preventScreenSaver = true
        drainChanges()
        XCTAssertFalse(assertion.isActive)
    }

    func testEachStoredPropertyPersists() {
        let settings = AppSettings(defaults: store.defaults)
        settings.startAtLogin = true
        settings.startSessionAtLaunch = true
        settings.showIconInDock = true
        settings.showInstructionMessage = true
        settings.showCountdown = false
        settings.hideCountdownSeconds = true
        settings.keepDisplayAwake = false
        settings.stayAwakeWithLidClosed = true
        settings.stayAwakeLoggedOut = true
        settings.appearanceModeRaw = "dark"
        settings.autoCheckUpdates = false
        settings.updateChannelRaw = "beta"
        settings.sleepBelowBatteryPercent = 20
        settings.dimDisplaysWhenIdle = true
        settings.dimDelay = .fifteen

        let reloaded = AppSettings(defaults: store.defaults)
        XCTAssertTrue(reloaded.startAtLogin)
        XCTAssertTrue(reloaded.startSessionAtLaunch)
        XCTAssertTrue(reloaded.showIconInDock)
        XCTAssertTrue(reloaded.showInstructionMessage)
        XCTAssertFalse(reloaded.showCountdown)
        XCTAssertTrue(reloaded.hideCountdownSeconds)
        XCTAssertFalse(reloaded.keepDisplayAwake)
        XCTAssertTrue(reloaded.stayAwakeWithLidClosed)
        XCTAssertTrue(reloaded.stayAwakeLoggedOut)
        XCTAssertEqual(reloaded.appearanceModeRaw, "dark")
        XCTAssertFalse(reloaded.autoCheckUpdates)
        XCTAssertEqual(reloaded.updateChannelRaw, "beta")
        XCTAssertEqual(reloaded.sleepBelowBatteryPercent, 20)
        XCTAssertTrue(reloaded.dimDisplaysWhenIdle)
        XCTAssertEqual(reloaded.dimDelay, .fifteen)
    }

    func testIconStyleGetAndSet() {
        let settings = AppSettings(defaults: store.defaults)
        XCTAssertEqual(settings.iconStyle, .macBook)
        settings.iconStyle = .coffeeType3
        XCTAssertEqual(settings.iconStyleRaw, "coffeeType3")
        XCTAssertEqual(settings.iconStyle, .coffeeType3)
    }

    func testIconStyleFallsBackOnUnknownRawValue() {
        let settings = AppSettings(defaults: store.defaults)
        settings.iconStyleRaw = "not-a-real-style"
        XCTAssertEqual(settings.iconStyle, .macBook)
    }

    func testIconStylePickedInAnEarlierVersionIsKept() {
        for stored in ["coffeeType1", "coffeeType2", "coffeeType3"] {
            store.defaults.set(stored, forKey: "iconStyle")
            XCTAssertEqual(AppSettings(defaults: store.defaults).iconStyle.rawValue, stored)
        }
    }

    func testReadingTheDefaultIconStyleDoesNotStoreIt() {
        _ = AppSettings(defaults: store.defaults).iconStyle
        XCTAssertNil(store.defaults.string(forKey: "iconStyle"))
    }

    func testAppearanceModeGetAndSet() {
        let settings = AppSettings(defaults: store.defaults)
        XCTAssertEqual(settings.appearanceMode, .auto)
        settings.appearanceMode = .dark
        XCTAssertEqual(settings.appearanceModeRaw, "dark")
        XCTAssertEqual(settings.appearanceMode, .dark)
    }

    func testAppearanceModeFallsBackOnUnknownRawValue() {
        let settings = AppSettings(defaults: store.defaults)
        settings.appearanceModeRaw = "bogus"
        XCTAssertEqual(settings.appearanceMode, .auto)
    }

    func testUpdateChannelGetAndSet() {
        let settings = AppSettings(defaults: store.defaults)
        XCTAssertEqual(settings.updateChannel, .stable)
        settings.updateChannel = .beta
        XCTAssertEqual(settings.updateChannelRaw, "beta")
        XCTAssertEqual(settings.updateChannel, .beta)
    }

    func testUpdateChannelFallsBackOnUnknownRawValue() {
        let settings = AppSettings(defaults: store.defaults)
        settings.updateChannelRaw = "nope"
        XCTAssertEqual(settings.updateChannel, .stable)
    }

    func testDefaultDurationIsForeverWhenNegative() {
        let settings = AppSettings(defaults: store.defaults)
        settings.defaultDurationSeconds = -1
        XCTAssertEqual(settings.defaultDuration, .forever)
    }

    func testDefaultDurationReconstructsPreset() {
        let settings = AppSettings(defaults: store.defaults)
        settings.defaultDuration = .minutes(30)
        XCTAssertEqual(settings.defaultDurationSeconds, 1800)
        XCTAssertEqual(settings.defaultDuration, .minutes(30))
    }

    func testDefaultDurationFallsBackToCustom() {
        let settings = AppSettings(defaults: store.defaults)
        settings.defaultDurationSeconds = 123
        XCTAssertEqual(settings.defaultDuration, .custom(seconds: 123))
    }

    func testSettingDefaultDurationForeverStoresNegative() {
        let settings = AppSettings(defaults: store.defaults)
        settings.defaultDuration = .forever
        XCTAssertEqual(settings.defaultDurationSeconds, -1)
    }

    /// The store also holds window positions, the hot key and what sync remembers.
    func testObjectWillChangeIgnoresOtherPreferencesInTheStore() {
        let settings = AppSettings(defaults: store.defaults)
        settings.sleepBelowBatteryPercent = 20
        let changed = expectation(description: "nothing of ours changed")
        changed.isInverted = true
        RunLoop.main.run(until: Date() + 0.1)
        settings.objectWillChange.sink { _ in changed.fulfill() }.store(in: &cancellables)
        store.defaults.set(Data("x".utf8), forKey: SyncStateStore.key)
        store.defaults.set("0 0 720 690", forKey: "NSWindow Frame Settings")
        store.defaults.set(20, forKey: "sleepBelowBatteryPercent")
        wait(for: [changed], timeout: 0.3)
    }

    func testObjectWillChangeFollowsARealWrite() {
        let settings = AppSettings(defaults: store.defaults)
        let changed = expectation(description: "objectWillChange forwarded")
        changed.assertForOverFulfill = false
        settings.objectWillChange.sink { _ in changed.fulfill() }.store(in: &cancellables)
        store.defaults.set(30, forKey: "sleepBelowBatteryPercent")
        wait(for: [changed], timeout: 2.0)
        XCTAssertEqual(settings.sleepBelowBatteryPercent, 30)
    }

    func testObjectWillChangeIgnoresOtherStores() {
        let settings = AppSettings(defaults: store.defaults)
        let changed = expectation(description: "nothing of ours changed")
        changed.isInverted = true
        settings.objectWillChange.sink { _ in changed.fulfill() }.store(in: &cancellables)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults())
        wait(for: [changed], timeout: 0.3)
    }

    func testWritesGoToTheInjectedStore() {
        let settings = AppSettings(defaults: store.defaults)
        settings.hideCountdownSeconds = true
        XCTAssertEqual(store.defaults.object(forKey: "hideCountdownSeconds") as? Bool, true)
    }
}
