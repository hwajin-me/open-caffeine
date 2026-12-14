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

    func testOneFailureDoesNotStopTheRest() {
        actions.failing = ["helper", "files"]
        guard case .done(let problems) = removal.run(.everything) else { return XCTFail("not done") }
        XCTAssertEqual(problems.count, 2)
        XCTAssertTrue(actions.log.contains("settings"))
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
    func askHelperToRestoreSleep() { log.append("ask for sleep") }
    func unregisterHelper() throws { try attempt("helper") }
    func unregisterLoginItem() throws { try attempt("login") }
    func unregisterBrightnessGuard() throws { try attempt("guard") }
    func detachSyncedSettings() { log.append("detach sync") }
    func removeNotifications() { log.append("notifications") }
    func deleteSettings() { log.append("settings") }
    func deleteFiles() throws { try attempt("files") }
}
