@testable import OpenCaffeine
import XCTest

final class SettingsFileTests: XCTestCase {
    private var file = SettingsFile(drive: .temporaryDirectory)

    override func setUpWithError() throws {
        let drive = URL.temporaryDirectory.appending(path: "drive-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        file = SettingsFile(drive: drive)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.folder.path)
        try? FileManager.default.removeItem(at: file.drive)
    }

    private func document(_ key: String, _ value: JSONValue = .int(1)) -> SyncDocument {
        var document = SyncDocument()
        document.entries[key] = SyncEntry(
            value: value, modified: SyncTimestamp(milliseconds: 1_800_000_000_000), origin: "a"
        )
        return document
    }

    private func problem(_ work: () throws -> Void) -> SyncProblem? {
        do { try work() } catch { return SyncProblem(error) }
        return nil
    }

    func testDriveMustExistAndBeSignedIn() throws {
        XCTAssertNil(problem { try file.checkDrive() })
        file.isSignedIn = { false }
        XCTAssertEqual(problem { try file.checkDrive() }, .driveOff)
        file.isSignedIn = { true }
        try FileManager.default.removeItem(at: file.drive)
        XCTAssertEqual(problem { try file.checkDrive() }, .driveOff)
        XCTAssertEqual(problem { _ = try file.update(with: document("x")) }, .driveOff)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.drive.path))
    }

    func testFileOnlyInICloudIsNotTakenForAMissingOne() throws {
        try FileManager.default.createDirectory(at: file.folder, withIntermediateDirectories: true)
        let placeholder = file.folder.appending(path: ".Settings.json.icloud")
        try Data().write(to: placeholder)
        XCTAssertEqual(problem { _ = try file.update(with: document("x")) }, .notDownloaded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
    }

    func testNoAccess() throws {
        _ = try file.update(with: document("x"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.folder.path)
        XCTAssertEqual(problem { _ = try file.merge(document("y")) }, .noAccess)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: file.folder.path)
        XCTAssertEqual(problem { _ = try file.update(with: document("y")) }, .noAccess)
    }

    func testNothingNewMeansNoWrite() throws {
        _ = try file.update(with: document("x"))
        XCTAssertTrue(try file.merge(document("x")).isDone)
        XCTAssertTrue(try file.merge(SyncDocument()).isDone)
        XCTAssertFalse(try file.merge(document("y")).isDone)
    }

    func testConflictCopies() throws {
        _ = try file.update(with: document("x"))
        var resolved: [String] = []
        let good = try document("y").data()
        file.conflictCopies = { _ in [
            ConflictCopy(read: { good }, resolve: { resolved.append("good") }),
            ConflictCopy(read: { Data("{".utf8) }, resolve: { resolved.append("damaged") }),
            ConflictCopy(read: { throw CocoaError(.ubiquitousFileUnavailable) }, resolve: { resolved.append("away") })
        ] }
        XCTAssertFalse(try file.merge(SyncDocument()).isDone)
        XCTAssertEqual(resolved, [], "Looking changes nothing")
        XCTAssertEqual(try file.update(with: SyncDocument()).entries.keys.sorted(), ["x", "y"])
        XCTAssertEqual(resolved, ["good", "damaged"])
    }

    func testReadsNoMoreThanItNeedsOfALargeFile() throws {
        let url = file.drive.appending(path: "large")
        try Data(count: SyncDocument.maxBytes * 4).write(to: url)
        XCTAssertEqual(try SettingsFile.contents(of: url).count, SyncDocument.maxBytes + 1)
    }

    func testConflictCopyFromANewerVersionStopsEverything() throws {
        file.conflictCopies = { _ in [
            ConflictCopy(read: { Data(#"{"schema": 9}"#.utf8) }, resolve: { XCTFail("Must be kept") })
        ] }
        XCTAssertEqual(problem { _ = try file.update(with: document("x")) }, .newerVersion)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
    }

    // MARK: Problems and their text

    func testProblemsFromSystemErrors() {
        func wrapped(_ domain: String, _ code: Int) -> Error {
            CocoaError(.fileReadUnknown, userInfo: [NSUnderlyingErrorKey: NSError(domain: domain, code: code)])
        }
        XCTAssertEqual(SyncProblem(CocoaError(.ubiquitousFileUnavailable)), .notDownloaded)
        XCTAssertEqual(SyncProblem(wrapped(NSPOSIXErrorDomain, Int(EPERM))), .noAccess)
        XCTAssertEqual(SyncProblem(wrapped(NSPOSIXErrorDomain, Int(ETIMEDOUT))), .notDownloaded)
        XCTAssertEqual(SyncProblem(wrapped("NSFileProviderErrorDomain", -1004)), .notDownloaded)
        for error in [wrapped(NSPOSIXErrorDomain, Int(ENOSPC)), wrapped("Other", 1)] {
            XCTAssertEqual(SyncProblem(error), .failed(error.localizedDescription))
        }
    }

    func testStatusText() throws {
        let locale = Locale(identifier: "en_US"), zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func text(_ status: SyncStatus, now: Date) -> String? {
            // The time is followed by a narrow space.
            status.text(now: now, locale: locale, timeZone: zone)?.replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertNil(text(.off, now: date))
        XCTAssertEqual(text(.waiting, now: date), "Waiting for iCloud Drive…")
        XCTAssertEqual(text(.synced(date), now: date), "Last synced: 8:00 AM")
        XCTAssertEqual(text(.synced(date), now: date + 86400), "Last synced: Jan 15 at 8:00 AM")
        let problems: [SyncProblem] = [
            .driveOff, .noAccess, .notDownloaded, .newerVersion, .tooLarge, .failed("Disk full.")
        ]
        XCTAssertEqual(Set(problems.map(\.text)).count, problems.count)
        XCTAssertEqual(text(.problem(.failed("Disk full.")), now: date), "Couldn't sync your settings. Disk full.")
        XCTAssertTrue(SyncStatus.problem(.driveOff).isProblem)
        XCTAssertFalse(SyncStatus.waiting.isProblem)
        XCTAssertFalse(SyncStatus.synced(date).isProblem)
        XCTAssertTrue(SyncStatus.synced(date, hotKeyRefused: true).isProblem)
        XCTAssertNotEqual(text(.synced(date, hotKeyRefused: true), now: date), text(.synced(date), now: date))
    }
}
