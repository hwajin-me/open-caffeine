@testable import OpenCaffeine
import XCTest

/// A Mac that stays shut on a desk and one that travels, keeping different settings.
@MainActor
final class SettingsSyncProfileTests: SimulatedMacTestCase {
    /// `a` makes a "Desk" profile, used on `a` only, that lets the display sleep.
    private func makeDeskAndLaptop() throws -> (desk: SimulatedMac, laptop: SimulatedMac) {
        let (desk, laptop) = try makeSyncedPair()
        var profile: Profile?
        desk.editProfiles { engine in
            let id = engine.createProfile(named: "  Desk  ")
            guard var created = engine.library.profiles.first(where: { $0.id == id }) else { return }
            created.conditions = [ProfileCondition(rule: .device(ids: ["a"]))]
            created.settings.keepDisplayAwake = false
            engine.update(created)
            profile = created
        }
        try settle(desk, laptop)
        XCTAssertNotNil(profile)
        return (desk, laptop)
    }

    private func deskProfile(_ desk: SimulatedMac) throws -> String {
        try XCTUnwrap(desk.profiles.library.profiles.first).id
    }

    func testProfilesReachTheOtherMacAndEachUsesItsOwn() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let profile = try deskProfile(desk)
        XCTAssertEqual(laptop.profiles.library.profiles.map(\.name), ["Desk"])
        XCTAssertEqual(desk.profiles.active, profile)
        XCTAssertEqual(laptop.profiles.active, ProfileIDs.defaultID)
        XCTAssertFalse(desk.settings.keepDisplayAwake)
        XCTAssertTrue(laptop.settings.keepDisplayAwake)
        XCTAssertEqual(try desk.document().entries["devices/a/profile"]?.value, .string(profile))
        XCTAssertEqual(try desk.document().entries["devices/b/profile"]?.value, .string(SyncProfiles.shared))
    }

    func testChangeOutsideTheProfilesTabChangesTheProfileInUse() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let profile = try deskProfile(desk)
        desk.edit { $0.settings.keepDisplayAwake = true }
        try settle(desk, laptop)
        XCTAssertEqual(laptop.profiles.library.settings(of: profile)?.keepDisplayAwake, true)
        XCTAssertEqual(laptop.profiles.library.defaultSettings, desk.profiles.library.defaultSettings)
    }

    func testDefaultChangeReachesAMacOnDefault() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        desk.editProfiles { engine in
            var settings = engine.library.defaultSettings
            settings.defaultDurationSeconds = 3600
            engine.updateDefault(settings)
        }
        try settle(desk, laptop)
        XCTAssertEqual(laptop.settings.defaultDurationSeconds, 3600)
        XCTAssertEqual(desk.settings.defaultDurationSeconds, -1, "Desk keeps its own")
    }

    func testDeletingAProfileReachesTheOtherMac() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let profile = try deskProfile(desk)
        laptop.editProfiles { $0.delete(profile) }
        try settle(desk, laptop)
        XCTAssertTrue(desk.profiles.library.profiles.isEmpty)
        XCTAssertEqual(desk.profiles.active, ProfileIDs.defaultID)
        XCTAssertTrue(desk.settings.keepDisplayAwake)
    }

    func testMacSetUpAgainFindsItsProfile() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let profile = try deskProfile(desk)
        let again = try makeMac("again", device: "a", clock: desk.clock + 50)
        try again.writeFile(XCTUnwrap(laptop.fileText))
        again.turnOn()
        again.profiles.settingsDidChange()
        XCTAssertEqual(again.profiles.active, profile)
        XCTAssertFalse(again.settings.keepDisplayAwake)
    }

    func testCustomizedDefaultPredatingProfilesIsOfferedToAnEmptyDrive() throws {
        let mac = try makeMac("old")
        mac.settings.keepDisplayAwake = false
        XCTAssertTrue(mac.settings.profileLibrary.isEmpty)
        mac.turnOn()
        let value = try XCTUnwrap(mac.document().entries[LegacyProfiles.libraryKey]?.value)
        XCTAssertEqual(ProfileLibrary(json: value)?.defaultSettings.keepDisplayAwake, false)
        XCTAssertEqual(mac.file.writes, 1)
    }

    /// Versions before 1.8 put each Mac on a profile by hand.
    func testProfilesOfAnOlderVersionAreBroughtOver() throws {
        let old = try makeMac("a")
        let time = SyncTimestamp(milliseconds: 1_700_000_000_000)
        var document = SyncDocument()
        for (key, value) in [
            ("profiles/p1/name", JSONValue.string("Desk")),
            ("profiles/p1/keepDisplayAwake", .bool(false)),
            ("profiles/p1/dimDelayMinutes", .int(10)),
            ("profiles/p1/defaultDurationSeconds", .int(7200)),
            ("devices/a/profile", .string("p1")),
            ("devices/a/name", .string("Mac a")),
            ("devices/c/profile", .string("")),
            ("keepDisplayAwake", .bool(true)),
            ("dimDelayMinutes", .int(7))
        ] {
            document.entries[key] = SyncEntry(value: value, modified: time, origin: "old")
        }
        try old.writeFile(XCTUnwrap(String(bytes: document.data(), encoding: .utf8)))
        old.turnOn()
        old.edit { _ in }  // the library it made is shared after the quiet time
        let library = old.profiles.library
        XCTAssertEqual(library.profiles.map(\.id), ["p1"])
        XCTAssertEqual(library.profiles.first?.conditions.map(\.rule), [.device(ids: ["a"])])
        XCTAssertEqual(library.settings(of: "p1")?.dimDelaySeconds, 600)
        XCTAssertEqual(library.settings(of: "p1")?.defaultDurationSeconds, 7200)
        XCTAssertEqual(library.defaultSettings.dimDelaySeconds, 300, "Not a valid delay then")
        XCTAssertEqual(old.profiles.active, "p1")
        XCTAssertFalse(old.settings.keepDisplayAwake)
        XCTAssertNotNil(try old.document().entries[LegacyProfiles.libraryKey]?.value)
        // Once there is a library, old profiles are left alone.
        XCTAssertNil(LegacyProfiles.library(from: try old.document(), local: ProfileSettings()))
        XCTAssertNil(LegacyProfiles.library(from: SyncDocument(), local: ProfileSettings()))
        old.profiles.adoptLegacy(ProfileLibrary(defaultSettings: ProfileSettings()))
        XCTAssertEqual(old.profiles.library, library)
    }

    /// Say a cloned virtual Mac: both claim one device. They must not fight over its name.
    func testMacsWithOneDeviceIDStopRewritingTheFile() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let twin = try makeMac("twin", device: "a", clock: desk.clock + 50)
        try twin.writeFile(XCTUnwrap(laptop.fileText))
        twin.turnOn()
        try settle(twin, desk)
    }

    func testForgottenMacLeavesTheListUntilItSyncsAgain() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let profile = try deskProfile(desk)
        laptop.clock += 10
        laptop.sync.forgetDevice("a")
        laptop.sync.forgetDevice("b")
        laptop.sync.forgetDevice("nobody")
        XCTAssertEqual(laptop.sync.devices.map(\.id), ["b"])
        // Still in use: it puts itself back, with its profile.
        try settle(desk, laptop)
        XCTAssertEqual(laptop.sync.devices.map(\.id), ["a", "b"])
        XCTAssertEqual(try laptop.document().entries["devices/a/profile"]?.value, .string(profile))
        XCTAssertEqual(try laptop.document().entries["devices/a/name"]?.value, .string("Mac a"))
    }

    func testNoMacsAreListedWithoutProfiles() throws {
        let (first, second) = try makeSyncedPair()
        try settle(first, second)
        XCTAssertTrue(first.sync.devices.isEmpty)
    }

    func testCatalogIgnoresDamagedIDs() {
        var document = SyncDocument()
        let time = SyncTimestamp(milliseconds: 1_800_000_000_000)
        for (key, value) in [
            ("profiles/ok1/name", JSONValue.string("Desk")),
            ("profiles/ok0/name", .string("desk")),
            ("profiles/ok2/name", .string("Apple")),
            ("profiles/BAD/name", .string("Bad")),
            ("profiles/a/b/name", .string("Nested")),
            ("profiles/gone/name", .null),
            ("devices/ok1/profile", .string("ok1"))
        ] {
            document.entries[key] = SyncEntry(value: value, modified: time, origin: "x")
        }
        XCTAssertEqual(document.profiles.map(\.id), ["ok2", "ok0", "ok1"])
        XCTAssertTrue(document.isDeleted("gone"))
        XCTAssertFalse(document.isDeleted("missing"))
        XCTAssertFalse(document.isDeleted(SyncProfiles.shared))
        XCTAssertEqual(document.devices, [SyncDevice(id: "ok1", name: "Mac", profile: "ok1")])
    }

    func testDeviceIDHidesTheHardwareID() {
        let id = DeviceIdentity.hashed("00000000-1111-2222-3333-444444444444")
        XCTAssertEqual(id.count, 12)
        XCTAssertTrue(SyncProfiles.isValidID(id))
        XCTAssertFalse(id.contains("1111"))
        XCTAssertTrue(SyncProfiles.isValidID(DeviceIdentity.current))
        XCTAssertNotEqual(DeviceIdentity.computerName(), "")
        XCTAssertEqual(DeviceIdentity.computerName(nil), "Mac")
        XCTAssertEqual(DeviceIdentity.computerName(" Desk "), "Desk")
    }

    /// The app's own: the device's real name goes in the file once there are profiles.
    func testDefaultDeviceNameIsTheComputerName() throws {
        let store = TestDefaults(name: "\(TestDefaults.suiteName).name")
        defer { store.remove() }
        let settings = AppSettings(defaults: store.defaults)
        let drive = URL.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: drive) }
        let sync = SettingsSync(
            settings: settings,
            synced: SyncedSetting.all(settings: settings, defaults: store.defaults, hotKey: FakeHotKeyStore()),
            file: FolderSettingsFile(file: SettingsFile(drive: drive)),
            store: SyncStateStore(defaults: store.defaults),
            profiles: ProfileHooks(inUse: { true }),
            schedule: { _, _ in }
        )
        settings.syncWithICloud = true
        sync.settingsDidChange()
        XCTAssertEqual(sync.devices.map(\.name), [DeviceIdentity.computerName()])
        XCTAssertEqual(sync.devices.map(\.id), [DeviceIdentity.current])
    }

    func testDeviceIDWithoutHardwareIDIsMadeOnceAndKept() {
        let store = TestDefaults()
        defer { store.remove() }
        let id = DeviceIdentity.id(hardware: nil, defaults: store.defaults)
        XCTAssertTrue(SyncProfiles.isValidID(id))
        XCTAssertEqual(DeviceIdentity.id(hardware: nil, defaults: store.defaults), id)
    }
}
