@testable import OpenCaffeine
import XCTest

final class SessionResumeStoreTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var now: TimeInterval = 1000

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func store(boot: String = "A") -> SessionResumeStore {
        SessionResumeStore(url: folder.appending(path: "x/resume.json"), boot: boot) { [unowned self] in now }
    }

    func testATimedSessionGoesOnWhereItWouldBeNow() {
        store().save(ResumableSession(duration: .minutes(30), elapsed: 600))
        now += 20
        XCTAssertEqual(store().take(), ResumableSession(duration: .minutes(30), elapsed: 620))
    }

    func testForeverGoesOn() {
        store().save(ResumableSession(duration: .forever, elapsed: 5))
        XCTAssertEqual(store().take()?.duration, .forever)
    }

    func testWorksOnce() {
        store().save(ResumableSession(duration: .forever, elapsed: 5))
        _ = store().take()
        XCTAssertNil(store().take())
    }

    func testRunOutOldAndForeignRecordsAreDropped() {
        struct Case {
            let name: String, duration: CaffeineDuration, pause: TimeInterval, boot: String
        }
        let cases = [
            Case(name: "ran out", duration: .minutes(1), pause: 60, boot: "A"),
            Case(name: "old", duration: .forever, pause: 601, boot: "A"),
            Case(name: "from the future", duration: .forever, pause: -1, boot: "A"),
            Case(name: "from before a restart", duration: .forever, pause: 1, boot: "B")
        ]
        for test in cases {
            store().save(ResumableSession(duration: test.duration, elapsed: 0))
            now += test.pause
            XCTAssertNil(store(boot: test.boot).take(), test.name)
            XCTAssertNil(store().take(), "\(test.name): must be deleted")
        }
    }

    func testLaterIdleSaveClearsAPreviousSession() {
        store().save(ResumableSession(duration: .forever, elapsed: 1))
        store().save(nil)
        XCTAssertNil(store().take())
    }

    func testInvalidResumeDataIsConsumedWithoutStartingASession() throws {
        store().save(ResumableSession(duration: .forever, elapsed: -1))
        XCTAssertNil(store().take())
        store().save(ResumableSession(duration: .custom(seconds: .greatestFiniteMagnitude), elapsed: 0))
        XCTAssertNil(store().take())
        let file = folder.appending(path: "x/resume.json")
        try Data(repeating: 32, count: 4097).write(to: file)
        XCTAssertNil(store().take())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testNothingToSaveOrRead() throws {
        store().save(nil)
        XCTAssertNil(store().take())
        try FileManager.default.createDirectory(at: folder.appending(path: "x"), withIntermediateDirectories: true)
        try Data("nonsense".utf8).write(to: folder.appending(path: "x/resume.json"))
        XCTAssertNil(store().take())
    }

    func testAnUnwritableFolderIsSurvived() throws {
        try Data().write(to: folder)  // a file where the folder should be
        store().save(ResumableSession(duration: .forever, elapsed: 0))
        XCTAssertNil(store().take())
    }

    /// A record that can't be deleted would come back at every launch.
    func testARecordThatCannotBeDeletedIsNotUsed() throws {
        store().save(ResumableSession(duration: .forever, elapsed: 0))
        let parent = folder.appending(path: "x").path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent) }
        XCTAssertNil(store().take())
    }
}
