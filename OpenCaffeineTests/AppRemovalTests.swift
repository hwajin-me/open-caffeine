@testable import OpenCaffeine
import XCTest

final class AppRemovalTests: XCTestCase {
    private let actions = FakeRemoval()
    private var waited: TimeInterval = 0
    private lazy var removal = AppRemoval(actions: actions) { [unowned self] delay in
        waited += delay
        actions.timePasses(to: waited)
    }

    func testPlainUninstallKeepsSettings() {
        XCTAssertEqual(removal.run(.systemItems), .done(problems: []))
        XCTAssertEqual(actions.log, ["quit", "end", "brightness", "helper", "login", "guard"])
    }

    /// Syncing stops before the settings go, so their deletion can't reach other Macs.
    func testRemovingEverythingInOrder() {
        XCTAssertEqual(removal.run(.everything), .done(problems: []))
        XCTAssertEqual(actions.log, [
            "quit", "end", "brightness", "helper", "login", "guard",
            "detach sync", "notifications", "settings", "files"
        ])
    }

    func testWaitsForSleepToComeBackFirst() {
        actions.sleepComesBackAfter = 3
        XCTAssertEqual(removal.run(.systemItems), .done(problems: []))
        XCTAssertEqual(actions.log, ["quit", "end", "brightness", "ask for sleep", "helper", "login", "guard"])
        XCTAssertEqual(waited, 3)
    }

    /// Only the helper can turn sleep back on, so it must not go while sleep is off.
    func testStopsWhileSleepIsStillDisabled() {
        actions.sleepComesBackAfter = .infinity
        XCTAssertEqual(removal.run(.everything), .sleepStillDisabled)
        XCTAssertFalse(actions.log.contains("helper"))
        XCTAssertFalse(actions.log.contains("settings"))
        XCTAssertEqual(waited, AppRemoval.longestWait)
    }

    func testStopsWhileAnotherCopyRuns() {
        actions.othersQuit = false
        XCTAssertEqual(removal.run(.everything), .appStillRunning)
        XCTAssertEqual(actions.log, ["quit"])
    }

    func testRegistrationFailureKeepsSettingsAndCanBeRetried() {
        for item in ["helper", "login", "guard"] {
            let actions = FakeRemoval()
            actions.failing = [item]
            let removal = AppRemoval(actions: actions) { _ in XCTFail("unexpected wait") }
            if case .done = removal.run(.everything) { XCTFail("Reported success for \(item)") }
            XCTAssertFalse(actions.log.contains("detach sync"))
            XCTAssertFalse(actions.log.contains("settings"))
            XCTAssertFalse(actions.log.contains("files"))
            actions.failing = []
            XCTAssertEqual(removal.run(.everything), .done(problems: []))
            XCTAssertEqual(actions.log.filter { $0 == "settings" }.count, 1)
        }
    }

    func testUnrestoredDisplayKeepsGuardAndJournalForRetry() {
        actions.brightnessRestored = false
        for scope in [AppRemoval.Scope.systemItems, .everything] {
            if case .done = removal.run(scope) { XCTFail("Still waiting for a display") }
            XCTAssertFalse(actions.log.contains("helper"))
            XCTAssertFalse(actions.log.contains("guard"))
            XCTAssertFalse(actions.log.contains("files"))
        }
        actions.brightnessRestored = true
        XCTAssertEqual(removal.run(.everything), .done(problems: []))
    }

    func testFileFailureAfterDetachingSyncReportsTheLeftovers() {
        actions.failing = ["files"]
        guard case .done(let problems) = removal.run(.everything) else { return XCTFail("not done") }
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(actions.log.contains("settings"))
    }

    func testDiscardingOfflineBrightnessNeedsExplicitConsentAndAnUnchangedJournal() {
        let journal = FakeJournal()
        let displays = FakeDisplays(["a": 0.6])
        let entry = DimmedDisplay(id: "a", hardware: "hw-a", level: 0.7)
        let saved = BrightnessJournal(owner: "old", displays: [entry])
        func canRemove(_ confirm: () -> Bool) -> Bool {
            AppRemoval.canLeaveDisplays(journal: journal, control: displays, confirm: confirm)
        }
        XCTAssertTrue(canRemove { XCTFail("No journal"); return false })
        journal.stored = saved
        XCTAssertFalse(canRemove { XCTFail("Display is connected"); return true })
        displays.screens["a"]?.isOnline = false
        XCTAssertFalse(canRemove { false })
        XCTAssertTrue(canRemove { true })
        XCTAssertFalse(canRemove {
            displays.screens["a"]?.isOnline = true
            return true
        })
        displays.screens["a"]?.isOnline = false
        XCTAssertFalse(canRemove {
            journal.stored?.generation += 1
            return true
        })
        journal.isUnreadable = true
        XCTAssertFalse(canRemove { XCTFail("Unreadable"); return true })
    }

    func testReconnectedDisplayOnAnotherPortKeepsItsBrightnessRecord() {
        let journal = FakeJournal()
        let displays = FakeDisplays(["new-port": 0])
        let entry = DimmedDisplay(id: "old-port", hardware: "hw-new-port", level: 0.75)
        journal.stored = BrightnessJournal(owner: "old", displays: [entry])
        XCTAssertFalse(AppRemoval.canLeaveDisplays(journal: journal, control: displays) {
            XCTFail("A changed display UUID does not mean the display is gone")
            return true
        })
        displays.screens["new-port"]?.hardware = "different-monitor"
        XCTAssertTrue(AppRemoval.canLeaveDisplays(journal: journal, control: displays) {
            journal.stored = nil  // the guard finished its restore while the dialog was open
            return true
        })
    }

    // MARK: Files

    func testDeletesItsOwnFilesAndNothingElse() throws {
        let library = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: library) }
        let own = RemovalFiles.urls(in: library, bundleID: "com.example.app")
        let foreign = library.appending(path: "Application Support/com.example.other")
        let iCloud = library.appending(path: "Mobile Documents/com~apple~CloudDocs/Open Caffeine/settings.json")
        for url in own.dropLast() + [foreign, iCloud] {  // the last one is missing: fine
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try RemovalFiles.delete(in: library, bundleID: "com.example.app")
        XCTAssertFalse(own.contains { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: iCloud.path))
    }

    func testReportsAFileThatStays() throws {
        let library = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let caches = library.appending(path: "Caches")
        try FileManager.default.createDirectory(
            at: caches.appending(path: "com.example.app"), withIntermediateDirectories: true
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: caches.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: caches.path)
            try? FileManager.default.removeItem(at: library)
        }
        XCTAssertThrowsError(try RemovalFiles.delete(in: library, bundleID: "com.example.app"))
    }

    // MARK: Command line

    func testANormalLaunchIsNoCommand() {
        XCTAssertNil(CommandLineMode(arguments: ["Open Caffeine"]))
        XCTAssertNil(CommandLineMode(arguments: ["Open Caffeine", "-NSDocumentRevisionsDebugMode", "YES"]))
    }

    /// Only an uninstall takes the helper's approval away; an upgrade or a reinstall,
    /// or a Homebrew that changed its ways, leaves it alone.
    func testHomebrewCalls() {
        let brew = "/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby -W1 -- "
            + "/opt/homebrew/Library/Homebrew/brew.rb "
        let cases: [(call: String, expected: AppRemoval.Scope?)] = [
            (brew + "uninstall --cask open-caffeine", .systemItems),
            (brew + "--verbose rm open-caffeine", .systemItems),
            (brew + "remove open-caffeine", .systemItems),
            (brew + "upgrade open-caffeine", nil),
            (brew + "upgrade uninstall", nil),
            (brew + "reinstall open-caffeine", nil),
            (brew + "install --force open-caffeine", nil),
            (brew, nil),
            ("-zsh", nil)
        ]
        let mode = CommandLineMode(arguments: ["app", "--remove-system-items", "--if-uninstalling"])
        for test in cases {
            XCTAssertEqual(mode?.scope { ["/bin/sh -c x", test.call, "-zsh"] }, test.expected, test.call)
        }
    }

    func testCommandsThatNeedNoCheck() {
        XCTAssertEqual(CommandLineMode(arguments: ["app", "--remove-system-items"])?.scope { [] }, .systemItems)
        XCTAssertEqual(CommandLineMode(arguments: ["app", "--remove-everything"])?.scope { [] }, .everything)
    }
}

private final class FakeRemoval: RemovalActions {
    var brightnessRestored = true
    var log: [String] = []
    var othersQuit = true
    var failing: Set<String> = []
    var sleepComesBackAfter: TimeInterval = 0
    private(set) lazy var sleepMayBeDisabled = sleepComesBackAfter > 0

    func timePasses(to time: TimeInterval) {
        if time >= sleepComesBackAfter { sleepMayBeDisabled = false }
    }

    private func attempt(_ step: String) throws {
        log.append(step)
        if failing.contains(step) { throw CocoaError(.fileWriteNoPermission) }
    }

    func quitOtherCopies() -> Bool {
        log.append("quit")
        return othersQuit
    }

    func endSession() { log.append("end") }
    func restoreBrightness() { log.append("brightness") }
    func canFinishBrightnessRecovery() -> Bool { brightnessRestored }
    func askHelperToRestoreSleep() { log.append("ask for sleep") }
    func unregisterHelper() throws { try attempt("helper") }
    func unregisterLoginItem() throws { try attempt("login") }
    func unregisterBrightnessGuard() throws { try attempt("guard") }
    func detachSyncedSettings() { log.append("detach sync") }
    func removeNotifications() { log.append("notifications") }
    func deleteSettings() { log.append("settings") }
    func deleteFiles() throws { try attempt("files") }
}
