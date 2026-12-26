@testable import OpenCaffeine
import XCTest

@MainActor
final class SettingsSyncTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    private var created: SimulatedMac?

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        created = try SimulatedMac("solo", in: folder)
    }

    override func tearDown() async throws {
        created?.store.remove()
        created = nil
        try FileManager.default.removeItem(at: folder)
    }

    private func mac() throws -> SimulatedMac { try XCTUnwrap(created) }

    func testOffByDefaultAndTouchesNothing() throws {
        let mac = try mac()
        mac.edit { $0.settings.appearanceMode = .dark }
        mac.sync.refresh()
        mac.sync.appWillTerminate()
        XCTAssertEqual(mac.sync.status, .off)
        XCTAssertFalse(mac.file.isWatching)
        XCTAssertEqual(mac.file.exchanges, 0)
        XCTAssertNil(mac.store.defaults.object(forKey: SyncStateStore.key))
    }

    func testRemovalLeavesTheSharedFileAlone() throws {
        let mac = try mac()
        mac.turnOn()
        mac.edit { $0.settings.appearanceMode = .dark }
        let original = try XCTUnwrap(mac.fileText)
        mac.sync.detachForRemoval()
        mac.sync.refresh()
        XCTAssertFalse(mac.file.isWatching)
        XCTAssertEqual(mac.sync.status, .off)
        XCTAssertEqual(mac.fileText, original)
    }

    func testNothingToShareMakesNoFile() throws {
        let mac = try mac()
        mac.turnOn()
        XCTAssertNil(mac.fileText)
        XCTAssertTrue(mac.file.isWatching)
        XCTAssertEqual(mac.sync.status, .synced(Date(timeIntervalSince1970: mac.clock)))
    }

    func testASliderDragIsWrittenOnce() throws {
        let mac = try mac()
        mac.turnOn()
        for percent in stride(from: 5, through: 50, by: 5) {
            mac.settings.sleepBelowBatteryPercent = percent
            mac.sync.settingsDidChange()
        }
        XCTAssertEqual(mac.file.writes, 0)
        XCTAssertEqual(mac.schedule.pending.first?.delay, SettingsSync.quietTime)
        mac.schedule.fire()
        XCTAssertEqual(mac.file.writes, 1)
        XCTAssertEqual(try mac.document().entries["sleepBelowBatteryPercent"]?.value, .int(50))
    }

    func testOtherPreferencesDoNotTouchTheFile() throws {
        let mac = try mac()
        mac.turnOn()
        let exchanges = mac.file.exchanges
        mac.edit { $0.settings.showIconInDock = true }
        XCTAssertEqual(mac.file.exchanges, exchanges)
    }

    func testChangeJustBeforeQuittingKeepsItsTimeAndIsWrittenAtTheNextLaunch() throws {
        let mac = try mac()
        mac.turnOn()
        mac.settings.appearanceMode = .dark
        mac.sync.appWillTerminate()
        XCTAssertNil(mac.fileText)
        let changed = SyncTimestamp(Date(timeIntervalSince1970: mac.clock))
        mac.clock += 5000
        mac.relaunch()
        XCTAssertEqual(try mac.document().entries["appearanceMode"]?.modified, changed)
    }

    func testChangesDuringASlowExchangeFollowInASecondOne() throws {
        let mac = try mac()
        mac.turnOn()
        mac.file.isSlow = true
        mac.edit { $0.settings.appearanceMode = .dark }
        let exchanges = mac.file.exchanges
        mac.edit { $0.settings.appearanceMode = .light }
        mac.sync.refresh()
        XCTAssertEqual(mac.file.exchanges, exchanges, "One at a time")
        mac.file.answer()
        XCTAssertEqual(mac.file.exchanges, exchanges + 1)
        XCTAssertEqual(mac.settings.appearanceMode, .light)
        XCTAssertEqual(try mac.document().entries["appearanceMode"]?.value, .string("light"))
    }

    func testAnswerAfterTurningOffIsIgnored() throws {
        let mac = try mac()
        try mac.writeFile("""
        {"schema": 1, "settings": {"appearanceMode": {"value": "dark", "modified": "2027-01-01T00:00:00Z"}}}
        """)
        mac.file.isSlow = true
        mac.turnOn()
        mac.turnOff()
        mac.file.answer()
        XCTAssertEqual(mac.sync.status, .off)
        XCTAssertEqual(mac.settings.appearanceMode, .auto)
        XCTAssertFalse(mac.file.isWatching)
    }

    func testQueuedNotificationsCannotRestartASupersededSync() throws {
        let mac = try mac()
        mac.turnOn()
        let stale = mac.file.queuedNotifications()
        mac.turnOff()
        stale()
        XCTAssertEqual(mac.sync.status, .off)
        mac.turnOn()
        let count = mac.file.exchanges
        stale()
        XCTAssertEqual(mac.file.exchanges, count)
        mac.file.fileChanged()
        XCTAssertEqual(mac.file.exchanges, count + 1)
    }

    func testNoDiskGrowthAcrossRepeatedUnchangedExchanges() throws {
        let mac = try mac()
        mac.settings.appearanceMode = .dark
        mac.turnOn()
        let bytes = try XCTUnwrap(mac.fileText)
        let writes = mac.file.writes
        let folder = mac.file.file.folder
        for _ in 0..<50 { mac.sync.refresh() }
        XCTAssertEqual(mac.file.writes, writes)
        XCTAssertEqual(mac.fileText, bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [SettingsFile.fileName])
    }

    func testPassingProblemsAreRetriedAFewTimes() throws {
        let mac = try mac()
        mac.file.problem = .failed("Disk full.")
        mac.turnOn()
        var delays: [TimeInterval] = []
        while let next = mac.schedule.pending.last {
            delays.append(next.delay)
            mac.schedule.fire()
        }
        XCTAssertEqual(delays, SettingsSync.retryDelays)
        XCTAssertEqual(mac.sync.status, .problem(.failed("Disk full.")))
        // A failed write that looks like a change doesn't set off more writes.
        let exchanges = mac.file.exchanges
        mac.file.fileChanged()
        mac.file.fileChanged()
        XCTAssertEqual(mac.file.exchanges, exchanges)
        XCTAssertEqual(mac.schedule.pending.last?.delay, SettingsSync.retryDelays.last)
        // Then something else happens, and it starts over.
        mac.sync.refresh()
        mac.file.fileChanged()
        mac.file.problem = nil
        mac.schedule.fire()
        XCTAssertEqual(mac.sync.status, .synced(Date(timeIntervalSince1970: mac.clock)))
    }

    /// After giving up, signing in to iCloud is worth an attempt right away.
    func testAccountChangeRetriesAtOnce() throws {
        let mac = try mac()
        mac.file.problem = .notDownloaded
        mac.turnOn()
        while !mac.schedule.pending.isEmpty { mac.schedule.fire() }
        mac.file.problem = nil
        mac.file.accountChanged()
        XCTAssertEqual(mac.sync.status, .synced(Date(timeIntervalSince1970: mac.clock)))
    }

    func testProblemsForTheUserAreNotRetried() throws {
        for problem in [SyncProblem.driveOff, .noAccess, .newerVersion] {
            let mac = try mac()
            mac.file.problem = problem
            mac.turnOn()
            XCTAssertEqual(mac.sync.status, .problem(problem))
            XCTAssertTrue(mac.schedule.pending.isEmpty)
            mac.turnOff()
        }
    }

    func testDriveTurnedOffKeepsSettingsAndDoesNotMakeAFolder() throws {
        let mac = try mac()
        mac.turnOn()
        mac.edit { $0.settings.appearanceMode = .dark }
        let drive = mac.file.file.drive
        try FileManager.default.removeItem(at: drive)
        mac.file.fileChanged()
        XCTAssertEqual(mac.sync.status, .problem(.driveOff))
        XCTAssertEqual(mac.settings.appearanceMode, .dark)
        XCTAssertFalse(FileManager.default.fileExists(atPath: drive.path))
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        mac.sync.refresh()
        XCTAssertEqual(try mac.document().entries["appearanceMode"]?.value, .string("dark"))
    }

    func testDamagedStateStartsOverWithICloudValues() throws {
        let mac = try mac()
        mac.turnOn()
        mac.edit { $0.settings.appearanceMode = .dark }
        mac.settings.appearanceMode = .light
        mac.store.defaults.set(Data("?".utf8), forKey: SyncStateStore.key)
        mac.relaunch()
        XCTAssertEqual(mac.settings.appearanceMode, .dark)
    }

    /// The app's path: the observer, not a direct call, notices the switch and changes.
    func testStartFollowsTheSwitchAndTheSettings() async throws {
        let mac = try mac()
        mac.sync.start()
        XCTAssertEqual(mac.sync.status, .off)
        mac.settings.syncWithICloud = true
        await waitUntil { mac.file.isWatching }
        mac.settings.keepDisplayAwake = false
        await waitUntil {
            mac.schedule.fire()
            return mac.fileText != nil
        }
        mac.hotKey.value = SyncedHotKey(keyCode: 8, carbonModifiers: 4096)
        await waitUntil {
            mac.schedule.fire()
            return mac.fileText?.contains("hotKey") == true
        }
        mac.settings.syncWithICloud = false
        await waitUntil { mac.sync.status == .off }
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated(condition)
        }, object: nil)
        await fulfillment(of: [met], timeout: 5)
    }
}
