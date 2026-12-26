@testable import OpenCaffeine
import XCTest

@MainActor
final class SettingsSyncTwoMacTests: SimulatedMacTestCase {
    // MARK: Turning sync on

    func testFirstMacWritesOnlyWhatItsUserChose() throws {
        let mac = try makeMac("a")
        mac.settings.appearanceMode = .dark
        mac.settings.startAtLogin = true
        mac.turnOn()
        XCTAssertEqual(Array(try mac.document().entries.keys), ["appearanceMode"])
        XCTAssertEqual(try mac.document().entries["appearanceMode"]?.value, .string("dark"))
        XCTAssertEqual(mac.sync.status, .synced(Date(timeIntervalSince1970: mac.clock)))
    }

    func testSecondMacTakesICloudValuesAndAddsItsOwnForTheRest() throws {
        let first = try makeMac("a"), second = try makeMac("b")
        first.settings.appearanceMode = .dark
        first.settings.sleepBelowBatteryPercent = 20
        first.turnOn()
        second.settings.appearanceMode = .light
        second.settings.showCountdown = false
        second.hotKey.value = SyncedHotKey(keyCode: 8, carbonModifiers: 4096)
        second.clock += 1000
        try second.writeFile(XCTUnwrap(first.fileText))
        second.turnOn()

        XCTAssertEqual(second.settings.appearanceMode, .dark)
        XCTAssertEqual(second.settings.sleepBelowBatteryPercent, 20)
        XCTAssertFalse(second.settings.showCountdown)
        try settle(first, second)
        XCTAssertEqual(first.settings.appearanceMode, .dark)
        XCTAssertFalse(first.settings.showCountdown)
        XCTAssertEqual(first.hotKey.value, second.hotKey.value)
        XCTAssertNotNil(first.hotKey.value)
    }

    /// The second Mac joined while iCloud hadn't shown it the file yet, so both wrote one.
    func testSecondMacThatCouldNotSeeTheFileStillDoesNotReplaceTheFirst() throws {
        for clockOfB: TimeInterval in [1_800_000_500, 1_800_000_000 - 500] {
            let first = try makeMac("a"), second = try makeMac("b", clock: clockOfB)
            first.turnOn()
            first.edit { $0.settings.appearanceMode = .dark }
            second.settings.appearanceMode = .light
            second.turnOn()
            XCTAssertEqual(second.settings.appearanceMode, .light)
            try second.receiveConflict(from: first)
            XCTAssertEqual(second.settings.appearanceMode, .dark)
            try settle(first, second)
            XCTAssertEqual(first.settings.appearanceMode, .dark)
            try [first, second].forEach { try FileManager.default.removeItem(at: $0.file.file.drive) }
            [first, second].forEach { $0.store.remove() }
        }
    }

    func testTurningOnAgainTakesICloudValues() throws {
        let (first, second) = try makeSyncedPair()
        second.turnOff()
        XCTAssertNil(second.store.defaults.data(forKey: SyncStateStore.key))
        second.edit { $0.settings.appearanceMode = .dark }
        XCTAssertEqual(second.fileText, first.fileText, "Off: the file isn't touched")
        second.turnOn()
        XCTAssertEqual(second.settings.appearanceMode, .light)
    }

    func testChangeMadeWhileTheFirstReadIsWaitingCounts() throws {
        let first = try makeMac("a"), second = try makeMac("b")
        first.settings.appearanceMode = .light
        first.turnOn()
        try second.writeFile(XCTUnwrap(first.fileText))
        second.file.isSlow = true
        second.turnOn()
        XCTAssertEqual(second.sync.status, .waiting)
        second.edit { $0.settings.appearanceMode = .dark }
        second.file.answer()
        XCTAssertEqual(second.settings.appearanceMode, .dark)
        try settle(first, second)
        XCTAssertEqual(first.settings.appearanceMode, .dark)
    }

    // MARK: Changes on both Macs

    func testChangesToDifferentSettingsAreBothKept() throws {
        let (first, second) = try makeSyncedPair()
        first.edit { $0.settings.sleepBelowBatteryPercent = 25 }
        second.edit { $0.settings.showCountdown = false }
        try first.receiveConflict(from: second)
        XCTAssertEqual(first.resolvedConflicts, 1)
        try settle(first, second)
        for mac in [first, second] {
            XCTAssertEqual(mac.settings.sleepBelowBatteryPercent, 25)
            XCTAssertFalse(mac.settings.showCountdown)
        }
    }

    func testLaterChangeToTheSameSettingWins() throws {
        let (first, second) = try makeSyncedPair()
        first.edit { $0.settings.iconStyle = .dot }
        second.clock += 60
        second.edit { $0.settings.iconStyle = .outlineMug }
        try second.receiveConflict(from: first)
        try settle(first, second)
        XCTAssertEqual(first.settings.iconStyle, .outlineMug)
        XCTAssertEqual(second.settings.iconStyle, .outlineMug)
    }

    func testChangesAtTheSameMomentEndTheSameOnBothMacs() throws {
        let (first, second) = try makeSyncedPair()
        first.edit { $0.settings.iconStyle = .dot }
        second.edit { $0.settings.iconStyle = .outlineMug }
        try first.receiveConflict(from: second)
        try settle(first, second)
        XCTAssertEqual(first.settings.iconStyle, second.settings.iconStyle)
    }

    /// This Mac's clock is an hour behind the one that made the last change.
    func testChangeMadeAfterSeeingAnotherWinsDespiteASlowClock() throws {
        let (first, second) = try makeSyncedPair(clockOfB: 1_800_000_000 - 3600)
        first.edit { $0.settings.appearanceMode = .dark }
        try second.receiveFile(from: first)
        second.edit { $0.settings.appearanceMode = .auto }
        try settle(first, second)
        XCTAssertEqual(first.settings.appearanceMode, .auto)
        XCTAssertEqual(second.settings.appearanceMode, .auto)
    }

    func testOfflineChangesAreMergedOnceOnline() throws {
        let (first, second) = try makeSyncedPair()
        second.file.problem = .notDownloaded
        second.edit { $0.settings.sleepBelowBatteryPercent = 10 }
        second.edit { $0.settings.sleepBelowBatteryPercent = 30 }
        XCTAssertEqual(second.sync.status, .problem(.notDownloaded))
        first.edit { $0.settings.hideCountdownSeconds = true }
        second.file.problem = nil
        second.relaunch()
        try second.receiveFile(from: first)
        try settle(first, second)
        for mac in [first, second] {
            XCTAssertEqual(mac.settings.sleepBelowBatteryPercent, 30)
            XCTAssertTrue(mac.settings.hideCountdownSeconds)
        }
    }

    func testClearedHotKeyIsClearedOnTheOtherMac() throws {
        let (first, second) = try makeSyncedPair()
        first.edit { $0.hotKey.value = SyncedHotKey(keyCode: 8, carbonModifiers: 4096) }
        try settle(first, second)
        XCTAssertNotNil(second.hotKey.value)
        XCTAssertEqual(second.hotKey.writes, 1)
        first.edit { $0.hotKey.value = nil }
        try settle(first, second)
        XCTAssertNil(second.hotKey.value)
        XCTAssertEqual(second.hotKey.writes, 2)
    }

    /// macOS uses the other Mac's hot key for something else on this one.
    func testHotKeyThatCannotBeUsedHereLeavesTheOldOneWorking() throws {
        let (first, second) = try makeSyncedPair()
        let old = SyncedHotKey(keyCode: 8, carbonModifiers: 4096)
        let new = SyncedHotKey(keyCode: 9, carbonModifiers: 4096)
        first.edit { $0.hotKey.value = old }
        try settle(first, second)
        second.hotKey.taken = new
        first.edit { $0.hotKey.value = new }
        try settle(first, second)
        XCTAssertEqual(second.hotKey.value, old)
        XCTAssertEqual(first.hotKey.value, new, "Keeping the old one here isn't a change")
        XCTAssertTrue(second.sync.status.isProblem)
        XCTAssertFalse(first.sync.status.isProblem)

        second.hotKey.taken = nil
        second.sync.refresh()
        XCTAssertEqual(second.hotKey.value, new)
        XCTAssertFalse(second.sync.status.isProblem)
    }

    func testTellsChangesFromAnotherMacApart() throws {
        let key = "sleepBelowBatteryPercent"
        let (first, second) = try makeSyncedPair()
        first.edit { $0.settings.sleepBelowBatteryPercent = 20 }
        try settle(first, second)
        XCTAssertFalse(first.sync.cameFromAnotherMac(key))
        XCTAssertTrue(second.sync.cameFromAnotherMac(key))
        second.settings.sleepBelowBatteryPercent = 25
        XCTAssertFalse(second.sync.cameFromAnotherMac(key))
        second.sync.refresh()
        second.edit { $0.settings.sleepBelowBatteryPercent = 20 }
        XCTAssertFalse(second.sync.cameFromAnotherMac(key), "Returning to a previous value is a local edit")
    }

    func testTwoRemoteLimitsInARowReplaceThePreviousOne() throws {
        let (first, second) = try makeSyncedPair()
        for limit in [15, 30] {
            first.edit { $0.settings.sleepBelowBatteryPercent = limit }
            try settle(first, second)
            XCTAssertEqual(second.settings.sleepBelowBatteryPercent, limit)
            XCTAssertTrue(second.sync.cameFromAnotherMac("sleepBelowBatteryPercent"))
        }
        second.edit { $0.settings.sleepBelowBatteryPercent = 15 }
        XCTAssertFalse(second.sync.cameFromAnotherMac("sleepBelowBatteryPercent"))
    }

    func testTurningSyncOffForgetsRemoteBatteryLimit() throws {
        let key = "sleepBelowBatteryPercent"
        let (first, second) = try makeSyncedPair()
        first.edit { $0.settings.sleepBelowBatteryPercent = 20 }
        try settle(first, second)
        XCTAssertTrue(second.sync.cameFromAnotherMac(key))
        second.turnOff()
        XCTAssertFalse(second.sync.cameFromAnotherMac(key))
    }

    func testSettingsThatBelongToOneMacStayThere() throws {
        let (first, second) = try makeSyncedPair()
        first.edit {
            $0.settings.startAtLogin = true
            $0.settings.startSessionAtLaunch = true
            $0.settings.showIconInDock = true
            $0.settings.showInstructionMessage = true
            $0.settings.profileSelection = "abc"
            $0.settings.autoCheckUpdates = false
            $0.settings.updateChannel = .beta
        }
        XCTAssertEqual(first.fileText, second.fileText)
        XCTAssertEqual(first.file.writes, 1)
    }

    // MARK: Echoes

    func testAppliedChangeIsNotSentBack() throws {
        let (first, second) = try makeSyncedPair()
        first.edit { $0.settings.appearanceMode = .dark }
        let writes = second.file.writes
        try second.receiveFile(from: first)
        second.sync.settingsDidChange()
        second.schedule.fire()
        second.relaunch()
        XCTAssertEqual(second.settings.appearanceMode, .dark)
        XCTAssertEqual(second.file.writes, writes)
        XCTAssertEqual(second.fileText, first.fileText)
    }
}
