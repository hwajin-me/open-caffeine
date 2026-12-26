@testable import OpenCaffeine
import XCTest

final class ScreenShareRelockTests: XCTestCase {
    private final class FakePreference: RelockPreference {
        var value: Bool?
        var sticks = true
        var writes: [Bool?] = []
        func set(_ value: Bool?) -> Bool {
            writes.append(value)
            guard sticks else { return false }
            self.value = value
            return true
        }
    }

    private var folder: URL!
    private var users: URL { folder.appendingPathComponent("users") }
    private var marker: URL { folder.appendingPathComponent("owned") }
    private let preference = FakePreference()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("relock-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    private func make(userExists: (UInt32) -> Bool = { _ in true }) -> ScreenShareRelock {
        ScreenShareRelock(
            store: LoggedOutUsers(url: users), ownedMarker: marker, preference: preference, userExists: userExists
        )
    }

    func testTurnsRelockOffAndPutsItBack() {
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        XCTAssertEqual(preference.value, false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))

        XCTAssertTrue(relock.set(false, for: 501))
        XCTAssertNil(preference.value)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: users.path))
    }

    func testPutsBackAnExplicitOn() {
        preference.value = true
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        XCTAssertEqual(preference.value, false)
        XCTAssertTrue(relock.isOwned)
        XCTAssertTrue(relock.set(false, for: 501))
        XCTAssertEqual(preference.value, true)
        XCTAssertFalse(relock.isOwned)
    }

    func testLeavesAValueSomeoneElseChangedSince() {
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        preference.value = true  // an administrator turned it back on
        XCTAssertTrue(relock.set(false, for: 501))
        XCTAssertEqual(preference.value, true)
        XCTAssertFalse(relock.isOwned)
    }

    func testStaysOffWhileAnotherUserWantsIt() {
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        XCTAssertTrue(relock.set(true, for: 502))
        XCTAssertTrue(relock.set(false, for: 501))
        XCTAssertEqual(preference.value, false)
        XCTAssertTrue(relock.isOn)
    }

    func testLeavesAPreferenceItDidNotSetAlone() {
        preference.value = false  // an administrator's choice
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        XCTAssertTrue(relock.set(false, for: 501))
        XCTAssertEqual(preference.value, false)
        XCTAssertTrue(preference.writes.isEmpty)
    }

    func testRemembersAcrossRestartsAndReappliesIt() {
        XCTAssertTrue(make().set(true, for: 501))
        preference.value = nil  // reset behind its back
        let restarted = make()
        XCTAssertTrue(restarted.isOn)
        XCTAssertTrue(restarted.apply())
        XCTAssertEqual(preference.value, false)
    }

    func testForgetsDeletedUsers() {
        XCTAssertTrue(make().set(true, for: 501))
        let restarted = make(userExists: { _ in false })
        XCTAssertFalse(restarted.isOn)
        XCTAssertTrue(restarted.apply())
        XCTAssertNil(preference.value)
    }

    func testReportsAPreferenceThatDidNotStick() {
        preference.sticks = false
        XCTAssertFalse(make().set(true, for: 501))
    }

    func testReportsAPreferenceThatCouldNotBePutBack() {
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        preference.sticks = false
        XCTAssertFalse(relock.set(false, for: 501))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))  // tries again later
    }

    func testOffWithoutHavingChangedAnythingIsFine() {
        XCTAssertTrue(make().set(false, for: 501))
        XCTAssertTrue(preference.writes.isEmpty)
    }

    /// The folder can't be made: a file is in its place.
    private func blockFolder() throws {
        try Data().write(to: folder)
    }

    func testReportsASettingThatCouldNotBeSaved() throws {
        try blockFolder()
        XCTAssertFalse(make().set(true, for: 501))
        XCTAssertTrue(preference.writes.isEmpty)
    }

    func testReportsAMarkerThatCouldNotBeWritten() throws {
        let relock = ScreenShareRelock(
            store: LoggedOutUsers(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("relock-users-\(UUID().uuidString)")),
            ownedMarker: marker, preference: preference, userExists: { _ in true }
        )
        try blockFolder()
        XCTAssertFalse(relock.set(true, for: 501))
        XCTAssertNil(preference.value)
        _ = relock.set(false, for: 501)  // cleans up the users file
    }

    func testForgetEveryoneReportsASettingThatCouldNotBeDeleted() throws {
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        XCTAssertFalse(relock.forgetEveryone())
        XCTAssertNil(preference.value)
        XCTAssertFalse(relock.isOn)
    }

    func testForgetEveryonePutsItBack() {
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        XCTAssertTrue(relock.forgetEveryone())
        XCTAssertNil(preference.value)
        XCTAssertFalse(relock.isOn)
    }

    func testFailedMarkerRemovalKeepsCleanupPendingWithoutRepeatingThePreferenceWrite() throws {
        let relock = make()
        XCTAssertTrue(relock.set(true, for: 501))
        try FileManager.default.removeItem(at: users)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        XCTAssertFalse(relock.forgetEveryone())
        XCTAssertTrue(relock.isOwned)
        XCTAssertNil(preference.value)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertTrue(relock.forgetEveryone())
        XCTAssertFalse(relock.isOwned)
        XCTAssertEqual(preference.writes.count, 2)
    }
}
