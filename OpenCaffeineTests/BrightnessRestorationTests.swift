@testable import OpenCaffeine
import XCTest

final class BrightnessRestorationTests: XCTestCase {
    private func entry(_ id: String, _ level: Float, hardware: String? = nil) -> DimmedDisplay {
        DimmedDisplay(id: id, hardware: hardware ?? "hw-" + id, level: level)
    }

    // MARK: When a level counts as too dark

    func testBlackIsAlwaysTooDark() {
        for original: Float in [0.03, 0.1, 0.5, 1] {
            XCTAssertTrue(BrightnessRestoration.isTooDark(0, original: original), "\(original)")
        }
    }

    func testOneStepOfTheBrightnessKeyIsTooDark() {
        XCTAssertTrue(BrightnessRestoration.isTooDark(1 / 16, original: 0.8))
    }

    func testAUsableLevelIsSomebodysChoice() {
        XCTAssertFalse(BrightnessRestoration.isTooDark(0.2, original: 1))
        XCTAssertFalse(BrightnessRestoration.isTooDark(1, original: 0.5))
    }

    func testALevelAsDimAsBeforeIsFine() {
        XCTAssertFalse(BrightnessRestoration.isTooDark(0.1, original: 0.1))
        XCTAssertFalse(BrightnessRestoration.isTooDark(0.09, original: 0.1))  // rounding
    }

    // MARK: Passes

    func testRestoresAndFinishesOnlyFromTheThirdPassOn() {
        let displays = FakeDisplays(["a": 0])
        var entries = [entry("a", 0.7)]
        entries = BrightnessRestoration.pass(entries, on: displays, attempt: 0)
        XCTAssertEqual(displays.level("a"), 0.7)
        entries = BrightnessRestoration.pass(entries, on: displays, attempt: 1)
        XCTAssertEqual(entries.count, 1)
        entries = BrightnessRestoration.pass(entries, on: displays, attempt: 2)
        XCTAssertTrue(entries.isEmpty)
        XCTAssertEqual(displays.setCount, 1)
    }

    func testADisconnectedDisplayStaysOnTheList() {
        let displays = FakeDisplays(["a": 0])
        displays.screens["a"]?.isOnline = false
        XCTAssertEqual(
            BrightnessRestoration.pass([entry("a", 0.7)], on: displays, attempt: 5), [entry("a", 0.7)]
        )
        XCTAssertEqual(displays.setCount, 0)
    }

    func testAnUnreadableLevelIsRestored() {
        let displays = FakeDisplays(["a": 0])
        displays.screens["a"]?.isReadable = false
        XCTAssertEqual(BrightnessRestoration.pass([entry("a", 0.7)], on: displays, attempt: 5).count, 1)
        XCTAssertEqual(displays.level("a"), 0.7)
    }

    func testADarkDisplayUnderANewIDIsRecognisedByItsHardware() {
        let displays = FakeDisplays(["new": 0])
        displays.screens["new"]?.hardware = "lg"
        let left = BrightnessRestoration.pass([entry("old", 0.7, hardware: "lg")], on: displays, attempt: 0)
        XCTAssertEqual(displays.level("new"), 0.7)
        XCTAssertEqual(left, [entry("new", 0.7, hardware: "lg")])
        XCTAssertTrue(BrightnessRestoration.pass(left, on: displays, attempt: 2).isEmpty)
    }

    func testATwinThatIsBrightOrHasItsOwnEntryIsNotMistakenForADisconnectedDisplay() {
        let displays = FakeDisplays(["twin": 0.5])
        displays.screens["twin"]?.hardware = "lg"
        let gone = entry("gone", 0.9, hardware: "lg")
        XCTAssertEqual(BrightnessRestoration.pass([gone], on: displays, attempt: 2), [gone])

        displays.screens["twin"]?.level = 0
        _ = BrightnessRestoration.pass([gone, entry("twin", 0.4, hardware: "lg")], on: displays, attempt: 0)
        XCTAssertEqual(displays.level("twin"), 0.4)
    }

    /// Both identical monitors came back under new ids, still fading in from black.
    func testTwinsUnderNewIDsEachGetALevelOfTheirOwn() {
        let displays = FakeDisplays(["x": 0, "y": 0])
        displays.screens["x"]?.hardware = "lg"
        displays.screens["y"]?.hardware = "lg"
        displays.screens["x"]?.isStuck = true  // still reads dark right after being set
        let left = BrightnessRestoration.pass(
            [entry("a", 0.7, hardware: "lg"), entry("b", 0.4, hardware: "lg")], on: displays, attempt: 0
        )
        XCTAssertEqual(displays.level("y"), 0.4)
        XCTAssertEqual(left.map(\.id), ["x", "y"])
    }

    /// A twin whose level can't be read counts as dark: better too bright than black.
    func testAnUnreadableTwinIsTakenForTheDisconnectedDisplay() {
        let displays = FakeDisplays(["new": 0])
        displays.screens["new"]?.hardware = "lg"
        displays.screens["new"]?.isReadable = false
        _ = BrightnessRestoration.pass([entry("old", 0.7, hardware: "lg")], on: displays, attempt: 0)
        XCTAssertEqual(displays.level("new"), 0.7)
    }

    // MARK: Working through the journal

    private func restore(_ journal: FakeJournal, _ displays: FakeDisplays, for seconds: TimeInterval) -> Bool {
        let time = ManualTime()
        var isFinished = false
        let restorer = BrightnessRestorer(journal: journal, control: displays, schedule: time.schedule)
        restorer.onFinish = { isFinished = true }
        restorer.start()
        time.advance(by: seconds)
        XCTAssertEqual(restorer.isActive, !isFinished)
        return isFinished
    }

    func testRestoresAtOnceAndForgetsWhatItSawBright() {
        let displays = FakeDisplays(["a": 0, "b": 0])
        let journal = FakeJournal()
        journal.stored = BrightnessJournal(owner: "app", displays: [entry("a", 1), entry("b", 0.5)])
        XCTAssertFalse(restore(journal, displays, for: 0))
        XCTAssertEqual(displays.level("a"), 1)
        XCTAssertEqual(displays.level("b"), 0.5)
        XCTAssertNotNil(journal.stored, "not read back yet")
        XCTAssertTrue(restore(journal, displays, for: 4))
        XCTAssertNil(journal.stored)
    }

    func testRetriesForAMinuteAndLeavesTheRestForLater() {
        let displays = FakeDisplays(["a": 0])
        displays.screens["a"]?.isStuck = true
        let journal = FakeJournal()
        journal.stored = BrightnessJournal(owner: "app", displays: [entry("a", 1)])
        XCTAssertTrue(restore(journal, displays, for: 120))
        XCTAssertEqual(displays.setCount, 8)
        XCTAssertEqual(journal.stored?.displays, [entry("a", 1)])
    }

    // MARK: The journal file

    func testTheJournalSurvivesOnDiskUntilItIsEmpty() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = BrightnessJournalFile(url: folder.appending(path: "new/journal.json"))
        XCTAssertNil(file.load())
        XCTAssertFalse(file.exists)
        try file.save(BrightnessJournal(owner: "x", displays: []))  // nothing there to remove

        let first = BrightnessJournal(owner: "x", displays: [entry("a", 0.7)])
        try file.save(first)
        XCTAssertEqual(file.load(), first)
        XCTAssertTrue(file.exists)
        let second = BrightnessJournal(owner: "x", displays: [entry("a", 0.7), entry("b", 1)])
        try file.save(second)
        XCTAssertEqual(file.load(), second)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "new").path)
        XCTAssertEqual(Set(files), ["journal.json", BrightnessJournalFile.backupName], "no draft left behind")

        try file.save(BrightnessJournal(owner: "x", displays: []))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
    }

    func testOnlyAFileSystemWithoutFullSyncFallsBackToFsync() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func failing(_ code: Int32) -> (Int32) -> Int32 { { _ in errno = code; return -1 } }
        XCTAssertNoThrow(try BrightnessJournalFile.flush(folder, fullSync: failing(ENOTSUP), sync: { _ in 0 }))
        XCTAssertThrowsError(try BrightnessJournalFile.flush(folder, fullSync: failing(ENOTSUP), sync: { _ in -1 }))
        XCTAssertThrowsError(
            try BrightnessJournalFile.flush(folder, fullSync: failing(EIO), sync: { _ in 0 }), "a real failure counts"
        )
        XCTAssertThrowsError(try BrightnessJournalFile.flush(folder.appending(path: "missing")))
    }

    func testAJournalThatCannotBeWrittenOrReadIsReported() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A folder with something in it stands where the file should go.
        let file = BrightnessJournalFile(url: folder.appending(path: "journal.json"))
        try FileManager.default.createDirectory(
            at: file.url.appending(path: "inside"), withIntermediateDirectories: true
        )
        XCTAssertThrowsError(try file.save(BrightnessJournal(owner: "x", displays: [entry("a", 1)])))
        XCTAssertNil(file.load())
        XCTAssertTrue(file.exists, "there, but unreadable")
    }
}
