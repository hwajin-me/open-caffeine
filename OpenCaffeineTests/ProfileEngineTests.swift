import Combine
@testable import OpenCaffeine
import XCTest

@MainActor
final class ProfileEngineTests: XCTestCase {
    /// Its own: engines of earlier tests are still alive and listening to theirs.
    private let store = TestDefaults(name: "\(TestDefaults.suiteName).\(UUID().uuidString)")
    private var settings: AppSettings!
    private let conditions = FakeConditions()
    private let ticker = ManualTicker()
    private var engine: ProfileEngine!

    override func setUp() async throws {
        settings = AppSettings(defaults: store.defaults)
        engine = makeEngine()
    }

    override func tearDown() async throws {
        store.remove()
    }

    private func makeEngine() -> ProfileEngine {
        let engine = ProfileEngine(settings: settings, sources: conditions, device: "mac1", tick: ticker.start)
        engine.reload()
        return engine
    }

    /// A profile used while `claude` runs, that lets the display sleep.
    @discardableResult
    private func makeAgentsProfile() throws -> Profile {
        let id = try XCTUnwrap(engine.createProfile(named: "Agents"))
        var profile = try XCTUnwrap(engine.library.profiles.first { $0.id == id })
        profile.conditions = [ProfileCondition(rule: .process(names: ["claude"]))]
        profile.settings.keepDisplayAwake = false
        profile.settings.dimDelaySeconds = 45
        engine.update(profile)
        return profile
    }

    func testStartsWithTheSettingsAsTheyAre() {
        XCTAssertEqual(engine.library.defaultSettings, settings.profileSettings)
        XCTAssertEqual(engine.active, ProfileIDs.defaultID)
        XCTAssertNil(store.defaults.object(forKey: "profileLibrary"), "Nothing saved until something changes")
        XCTAssertFalse(ticker.isRunning)
    }

    func testConditionsPickTheProfileAndPutInItsSettings() throws {
        let profile = try makeAgentsProfile()
        XCTAssertTrue(ticker.isRunning)
        XCTAssertEqual(ticker.interval, ProfileEngine.interval)
        XCTAssertEqual(conditions.prepared.last, [.processes])
        XCTAssertEqual(engine.active, ProfileIDs.defaultID)
        conditions.processes = ["claude"]
        ticker.fire()
        XCTAssertEqual(engine.active, profile.id)
        XCTAssertFalse(settings.keepDisplayAwake)
        XCTAssertEqual(settings.dimDelayInSeconds, 45)
        conditions.processes = []
        ticker.fire()
        XCTAssertEqual(engine.active, ProfileIDs.defaultID)
        XCTAssertTrue(settings.keepDisplayAwake)
        XCTAssertEqual(settings.dimDelayInSeconds, 300)
    }

    func testChangesElsewhereGoToTheProfileInUse() throws {
        let profile = try makeAgentsProfile()
        conditions.processes = ["claude"]
        engine.evaluate()
        settings.keepDisplayAwake = true
        settings.stayAwakeWithLidClosed = true
        engine.settingsDidChange()
        XCTAssertEqual(engine.library.settings(of: profile.id)?.keepDisplayAwake, true)
        XCTAssertEqual(engine.library.settings(of: profile.id)?.stayAwakeWithLidClosed, true)
        XCTAssertFalse(engine.library.defaultSettings.stayAwakeWithLidClosed)
        XCTAssertEqual(ProfileLibrary(text: settings.profileLibrary), engine.library)
        engine.settingsDidChange()  // nothing new
        XCTAssertEqual(ProfileLibrary(text: settings.profileLibrary), engine.library)
    }

    func testLibraryFromElsewhereIsUsed() throws {
        try makeAgentsProfile()
        var library = engine.library
        library.defaultSettings.defaultDurationSeconds = 3600
        settings.profileLibrary = library.text
        engine.settingsDidChange()
        XCTAssertEqual(engine.library, library)
        XCTAssertEqual(settings.defaultDurationSeconds, 3600)
        settings.profileLibrary = "damaged"
        engine.settingsDidChange()
        XCTAssertEqual(engine.library, library, "Kept")
        settings.profileLibrary = ProfileLibrary(defaultSettings: ProfileSettings()).text
        engine.settingsDidChange()
        XCTAssertTrue(engine.library.profiles.isEmpty)
        XCTAssertFalse(ticker.isRunning)
        XCTAssertEqual(conditions.prepared.last, [])
    }

    func testPickedByHand() throws {
        let profile = try makeAgentsProfile()
        engine.select(.fixed(profile.id))
        XCTAssertEqual(engine.active, profile.id)
        XCTAssertEqual(settings.profileSelection, profile.id)
        engine.select(.fixed(profile.id))  // nothing new
        settings.profileSelection = ""
        engine.settingsDidChange()
        XCTAssertEqual(engine.active, ProfileIDs.defaultID)
        engine.select(.fixed(profile.id))
        engine.delete(profile.id)
        XCTAssertEqual(engine.selection, .automatic)
        XCTAssertEqual(engine.active, ProfileIDs.defaultID)
        engine.delete(profile.id)  // gone already
    }

    func testDeviceOnlyProfileDoesNotNeedPeriodicReads() throws {
        var profile = try makeAgentsProfile()
        profile.conditions = [ProfileCondition(rule: .device(ids: [engine.device]))]
        engine.update(profile)
        XCTAssertEqual(engine.active, profile.id)
        XCTAssertFalse(ticker.isRunning)
        profile.conditions.append(ProfileCondition(rule: .process(names: ["claude"])))
        engine.update(profile)
        XCTAssertTrue(ticker.isRunning)
    }

    func testPinnedProfileSuspendsScansUntilAnEditorNeedsThem() throws {
        let profile = try makeAgentsProfile()
        engine.select(.fixed(profile.id))
        XCTAssertFalse(ticker.isRunning)
        XCTAssertEqual(conditions.prepared.last, [])
        conditions.processes = ["claude"]
        let reads = conditions.reads.count
        engine.previewConditions([.processes])
        engine.previewConditions([.processes])
        XCTAssertEqual(conditions.reads.count, reads + 1)
        XCTAssertTrue(ticker.isRunning)
        XCTAssertTrue(engine.context.processes.contains("claude"))
        XCTAssertEqual(engine.active, profile.id)
        engine.previewConditions([])
        XCTAssertFalse(ticker.isRunning)
        XCTAssertTrue(engine.context.processes.isEmpty)
        engine.select(.automatic)
        XCTAssertTrue(ticker.isRunning, "The active ID stayed the same, but matching resumes")
        XCTAssertEqual(engine.active, profile.id)
    }

    func testOnlyScheduledRulesNeedTimeChanges() {
        engine.previewConditions([.schedule])
        XCTAssertTrue(ticker.isRunning)
        let oldTime = engine.context.date
        conditions.date.addTimeInterval(120)
        ticker.fire()
        XCTAssertNotEqual(oldTime, engine.context.date)
        engine.previewConditions([.displays, .location])
        XCTAssertFalse(ticker.isRunning)
    }

    func testRemoteDeletionOfPinnedProfileReturnsToAutomatic() throws {
        let profile = try makeAgentsProfile()
        engine.select(.fixed(profile.id))
        settings.profileLibrary = ProfileLibrary(defaultSettings: ProfileSettings()).text
        engine.settingsDidChange()
        XCTAssertEqual(engine.active, ProfileIDs.defaultID)
        XCTAssertEqual(engine.selection, .automatic)
    }

    func testFocusAndOtherChangesAreHeard() throws {
        let id = try XCTUnwrap(engine.createProfile(named: "Focused"))
        var profile = try XCTUnwrap(engine.library.profiles.first { $0.id == id })
        profile.conditions = [ProfileCondition(rule: .focus)]
        engine.update(profile)
        engine.start()
        conditions.focusProfile = id
        conditions.subject.send()
        let expectation = expectation(description: "heard")
        DispatchQueue.main.async { expectation.fulfill() }
        wait(for: [expectation], timeout: 1)
        XCTAssertEqual(engine.active, id)
    }

    func testNamesAndOrder() throws {
        XCTAssertNil(engine.createProfile(named: "  "))
        XCTAssertNil(engine.createProfile(named: "default"))
        let desk = try XCTUnwrap(engine.createProfile(named: " Desk "))
        XCTAssertNil(engine.createProfile(named: "DESK"))
        let travel = try XCTUnwrap(engine.createProfile(named: "Travel"))
        XCTAssertEqual(engine.library.profiles.map(\.name), ["Desk", "Travel"])
        engine.move(travel, by: -1)
        XCTAssertEqual(engine.library.profiles.map(\.id), [travel, desk])
        engine.move(travel, by: -1)
        engine.move("gone", by: 1)
        XCTAssertEqual(engine.library.profiles.map(\.id), [travel, desk])
        var renamed = try XCTUnwrap(engine.library.profiles.last)
        renamed.name = "travel"
        engine.update(renamed)
        XCTAssertEqual(engine.library.profiles.last?.name, "Desk", "Taken")
        renamed.name = " Clamshell "
        renamed.settings.dimDelaySeconds = 1
        engine.update(renamed)
        XCTAssertEqual(engine.library.profiles.last?.name, "Clamshell")
        XCTAssertEqual(engine.library.profiles.last?.settings.dimDelaySeconds, 5)
        engine.update(Profile(id: "gone", name: "Gone", settings: ProfileSettings()))
        XCTAssertEqual(engine.library.profiles.count, 2)
        XCTAssertTrue(engine.canUseName("Clamshell", for: desk))
    }

    func testDuplicateCopiesConditions() throws {
        let original = try makeAgentsProfile()
        let copy = try XCTUnwrap(engine.createProfile(named: "Copy", copying: original.id))
        let made = try XCTUnwrap(engine.library.profiles.first { $0.id == copy })
        XCTAssertEqual(made.conditions.map(\.rule), original.conditions.map(\.rule))
        XCTAssertNotEqual(made.conditions.map(\.id), original.conditions.map(\.id))
        XCTAssertEqual(made.settings.dimDelaySeconds, 45)
    }

    func testDuplicateReservesSpaceForEachSuffix() throws {
        let name = String(repeating: "☕️", count: SyncProfiles.maxNameLength)
        XCTAssertNotNil(engine.createProfile(named: name))
        let profile = try XCTUnwrap(engine.library.profiles.first)
        for suffix in [" copy", " copy 2", " copy 3"] {
            let copy = engine.copyName(of: profile)
            XCTAssertTrue(copy.hasSuffix(suffix))
            XCTAssertEqual(copy.count, SyncProfiles.maxNameLength)
            XCTAssertNotNil(engine.createProfile(named: copy, copying: profile.id))
        }
    }

    func testDefaultSettings() {
        var settings = ProfileSettings()
        settings.dimDelaySeconds = 0
        settings.dimDisplaysWhenIdle = true
        engine.updateDefault(settings)
        XCTAssertEqual(engine.library.defaultSettings.dimDelaySeconds, 5)
        XCTAssertTrue(self.settings.dimDisplaysWhenIdle)
        XCTAssertEqual(self.settings.dimDelayInSeconds, 5)
    }

    /// "Don't lock" while on its own: a profile used when no monitor is in use.
    func testNoMonitorProfileKeepsTheMacUnlocked() throws {
        let id = try XCTUnwrap(engine.createProfile(named: "Alone"))
        var profile = try XCTUnwrap(engine.library.profiles.first { $0.id == id })
        profile.conditions = [ProfileCondition(negated: true, rule: .externalDisplay)]
        profile.settings.stayAwakeWithLidClosed = true
        profile.settings.keepUnlockedWithLidClosed = true
        engine.update(profile)
        XCTAssertEqual(conditions.prepared.last, [.displays])
        XCTAssertEqual(engine.active, id)
        XCTAssertTrue(settings.keepUnlockedWithLidClosed)
        conditions.externalDisplay = true
        conditions.subject.send()
        engine.evaluate()
        XCTAssertEqual(engine.active, ProfileIDs.defaultID)
        XCTAssertFalse(settings.keepUnlockedWithLidClosed)
    }

    func testRelaunchKeepsTheLibrary() throws {
        let profile = try makeAgentsProfile()
        conditions.processes = ["claude"]
        let again = makeEngine()
        XCTAssertEqual(again.library, engine.library)
        XCTAssertEqual(again.active, profile.id)
    }
}

final class AppSettingsProfileTests: XCTestCase {
    private let store = TestDefaults()

    override func tearDown() {
        store.remove()
    }

    func testDimDelayInSeconds() {
        let settings = AppSettings(defaults: store.defaults)
        XCTAssertEqual(settings.dimDelayInSeconds, 300, "From the minutes until set")
        settings.dimDelay = .two
        XCTAssertEqual(settings.dimDelayInSeconds, 120)
        settings.dimDelayInSeconds = 45
        XCTAssertEqual(settings.dimDelaySeconds, 45)
        settings.dimDelayInSeconds = 99_999
        XCTAssertEqual(settings.dimDelayInSeconds, 3600)
    }

    func testProfileSettingsWriteOnlyWhatDiffers() {
        let settings = AppSettings(defaults: store.defaults)
        let wanted = ProfileSettings(
            keepDisplayAwake: false, dimDisplaysWhenIdle: true, dimDelaySeconds: 20,
            defaultDurationSeconds: 1800, stayAwakeWithLidClosed: true, keepUnlockedWithLidClosed: true
        )
        settings.profileSettings = wanted
        XCTAssertEqual(settings.profileSettings, wanted)
        XCTAssertTrue(settings.keepUnlockedWithLidClosed)
        settings.profileSettings = wanted
        XCTAssertEqual(settings.defaultDuration, .minutes(30))
    }
}

// MARK: Editor conflicts

extension ProfileEngineTests {
    func testAnOpenDraftCanBeSavedSeparatelyAfterAChangeOrDeletion() throws {
        let original = try makeAgentsProfile()
        XCTAssertFalse(engine.hasChanged(since: original))
        var remote = original
        remote.name = "Remote"
        engine.update(remote)
        XCTAssertTrue(engine.hasChanged(since: original))
        var draft = original
        draft.settings.dimDelaySeconds = 37
        engine.saveCopy(of: draft)
        XCTAssertEqual(engine.library.profiles.first, remote)
        engine.delete(original.id)
        XCTAssertTrue(engine.hasChanged(since: original))
        engine.saveCopy(of: draft)
        XCTAssertEqual(engine.library.profiles.map(\.name), ["Agents copy", "Agents copy 2"])
        for saved in engine.library.profiles {
            XCTAssertNotEqual(saved.id, original.id)
            XCTAssertEqual(saved.settings.dimDelaySeconds, 37)
            XCTAssertEqual(saved.conditions.map(\.rule), original.conditions.map(\.rule))
            XCTAssertNotEqual(saved.conditions.map(\.id), original.conditions.map(\.id))
        }
    }

    func testOpenDefaultDraftDetectsASettingsChange() {
        let draft = Profile(id: ProfileIDs.defaultID, name: "Default", settings: engine.library.defaultSettings)
        XCTAssertFalse(engine.hasChanged(since: draft))
        var changed = draft.settings
        changed.keepDisplayAwake.toggle()
        engine.updateDefault(changed)
        XCTAssertTrue(engine.hasChanged(since: draft))
        engine.saveCopy(of: draft)
        XCTAssertEqual(engine.library.defaultSettings, changed)
        XCTAssertEqual(engine.library.profiles.first?.settings, draft.settings)
    }
}
