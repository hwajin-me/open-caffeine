@testable import OpenCaffeine
import XCTest

/// A Mac that stays shut on a desk and one that travels, keeping different settings.
@MainActor
final class SettingsSyncProfileTests: SimulatedMacTestCase {
    /// `a` makes a "Desk" profile and uses it; `b` stays on Shared.
    private func makeDeskAndLaptop() throws -> (desk: SimulatedMac, laptop: SimulatedMac) {
        let (desk, laptop) = try makeSyncedPair()
        desk.edit { $0.settings.sleepBelowBatteryPercent = 0 }
        laptop.edit { $0.settings.sleepBelowBatteryPercent = 20 }
        try settle(desk, laptop)
        desk.clock += 10
        desk.sync.createProfile(named: "  Desk  ")
        try settle(desk, laptop)
        return (desk, laptop)
    }

    func testNewProfileStartsFromThisMacsSettings() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let profile = desk.settings.syncProfile
        XCTAssertNotEqual(profile, SyncProfiles.shared)
        XCTAssertEqual(laptop.sync.profiles, [SyncProfile(id: profile, name: "Desk")])
        let document = try desk.document()
        XCTAssertEqual(document.entries["profiles/\(profile)/sleepBelowBatteryPercent"]?.value, .int(20))
        XCTAssertEqual(document.entries["profiles/\(profile)/keepDisplayAwake"]?.value, .bool(true))
        XCTAssertEqual(document.entries["devices/a/profile"]?.value, .string(profile))
        XCTAssertEqual(
            laptop.sync.devices,
            [SyncDevice(id: "a", name: "Mac a", profile: profile), SyncDevice(id: "b", name: "Mac b", profile: "")]
        )
    }

    func testProfiledSettingsStayApartAndTheRestIsShared() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        desk.edit {
            $0.settings.keepDisplayAwake = false
            $0.settings.dimDelayMinutes = 10
        }
        laptop.edit {
            $0.settings.sleepBelowBatteryPercent = 30
            $0.settings.appearanceMode = .dark
        }
        try settle(desk, laptop)

        XCTAssertFalse(desk.settings.keepDisplayAwake)
        XCTAssertTrue(laptop.settings.keepDisplayAwake)
        XCTAssertEqual(desk.settings.dimDelayMinutes, 10)
        XCTAssertNotEqual(laptop.settings.dimDelayMinutes, 10)
        XCTAssertEqual(desk.settings.sleepBelowBatteryPercent, 20)
        XCTAssertEqual(laptop.settings.sleepBelowBatteryPercent, 30)
        XCTAssertEqual(desk.settings.appearanceMode, .dark)
    }

    func testSecondMacOnTheProfileTakesItsSettings() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        desk.edit { $0.settings.keepDisplayAwake = false }
        try settle(desk, laptop)
        laptop.clock += 10
        laptop.sync.useProfile(desk.settings.syncProfile)
        XCTAssertFalse(laptop.settings.keepDisplayAwake)
        try settle(desk, laptop)

        laptop.sync.useProfile(SyncProfiles.shared)
        XCTAssertTrue(laptop.settings.keepDisplayAwake)
        try settle(desk, laptop)
        XCTAssertFalse(desk.settings.keepDisplayAwake)
    }

    /// The device ID is the hardware's, so a Mac set up again finds its profile.
    func testMacSetUpAgainFindsItsProfile() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        desk.edit { $0.settings.keepDisplayAwake = false }
        try settle(desk, laptop)
        let profile = desk.settings.syncProfile
        // New preferences, same hardware.
        let again = try makeMac("a-again", device: "a", clock: desk.clock + 100)
        XCTAssertEqual(again.settings.syncProfile, SyncProfiles.shared)
        try again.writeFile(XCTUnwrap(desk.fileText))
        again.turnOn()
        XCTAssertEqual(again.settings.syncProfile, profile)
        XCTAssertFalse(again.settings.keepDisplayAwake)
        try settle(again, laptop)
        XCTAssertTrue(laptop.settings.keepDisplayAwake)
    }

    func testDeletedProfileSendsItsMacsBackToShared() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        desk.edit { $0.settings.keepDisplayAwake = false }
        try settle(desk, laptop)
        laptop.clock += 10
        laptop.sync.deleteProfile(desk.settings.syncProfile)
        try settle(desk, laptop)

        XCTAssertEqual(desk.settings.syncProfile, SyncProfiles.shared)
        XCTAssertTrue(desk.settings.keepDisplayAwake)
        XCTAssertEqual(desk.sync.profiles, [])
        XCTAssertEqual(try desk.document().entries["devices/a/profile"]?.value, .string(""))
    }

    func testSwitchingWorksWithICloudOutOfReach() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        desk.edit { $0.settings.keepDisplayAwake = false }
        try settle(desk, laptop)
        laptop.file.problem = .driveOff
        laptop.sync.useProfile(desk.settings.syncProfile)
        XCTAssertFalse(laptop.settings.keepDisplayAwake)
        laptop.sync.useProfile(SyncProfiles.shared)
        XCTAssertTrue(laptop.settings.keepDisplayAwake)
    }

    func testDeletingThisMacsProfileGoesBackToSharedAtOnce() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        desk.edit { $0.settings.keepDisplayAwake = false }
        try settle(desk, laptop)
        desk.file.problem = .driveOff
        desk.sync.deleteProfile(desk.settings.syncProfile)
        XCTAssertEqual(desk.settings.syncProfile, SyncProfiles.shared)
        XCTAssertTrue(desk.settings.keepDisplayAwake)
        XCTAssertEqual(desk.sync.profiles, [])
    }

    func testRenamingADeletedProfileDoesNotBringItBack() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let profile = desk.settings.syncProfile
        laptop.clock += 10
        laptop.sync.deleteProfile(profile)
        try settle(desk, laptop)
        desk.clock += 10
        desk.sync.renameProfile(profile, to: "Back")
        try settle(desk, laptop)
        XCTAssertEqual(laptop.sync.profiles, [])
        XCTAssertTrue(try desk.document().isDeleted(profile))
    }

    func testNamesMustDiffer() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        XCTAssertFalse(desk.sync.canUseName("desk"))
        XCTAssertTrue(desk.sync.canUseName("Desk", for: desk.settings.syncProfile))
        laptop.sync.createProfile(named: "DESK")
        XCTAssertEqual(laptop.sync.profiles.count, 1)
        XCTAssertEqual(laptop.settings.syncProfile, SyncProfiles.shared)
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
        laptop.clock += 10
        laptop.sync.forgetDevice("a")
        laptop.sync.forgetDevice("b")
        laptop.sync.forgetDevice("nobody")
        XCTAssertEqual(laptop.sync.devices.map(\.id), ["b"])
        // Still in use: it puts itself back, with its profile.
        try settle(desk, laptop)
        XCTAssertEqual(laptop.sync.devices.map(\.id), ["a", "b"])
        XCTAssertEqual(try laptop.document().entries["devices/a/profile"]?.value, .string(desk.settings.syncProfile))
        XCTAssertEqual(try laptop.document().entries["devices/a/name"]?.value, .string("Mac a"))
    }

    func testRenameReachesTheOtherMac() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        laptop.clock += 10
        laptop.sync.renameProfile(desk.settings.syncProfile, to: "Clamshell")
        try settle(desk, laptop)
        XCTAssertEqual(desk.sync.profiles.map(\.name), ["Clamshell"])
    }

    func testBlankNamesAndSharedAreLeftAlone() throws {
        let (desk, laptop) = try makeDeskAndLaptop()
        let before = try desk.document()
        desk.sync.createProfile(named: "   ")
        desk.sync.renameProfile(SyncProfiles.shared, to: "Nope")
        desk.sync.deleteProfile(SyncProfiles.shared)
        desk.sync.renameProfile(desk.settings.syncProfile, to: "\n")
        try settle(desk, laptop)
        XCTAssertEqual(try desk.document(), before)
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
            schedule: { _, _ in }
        )
        settings.syncWithICloud = true
        sync.settingsDidChange()
        sync.createProfile(named: "Desk")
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
