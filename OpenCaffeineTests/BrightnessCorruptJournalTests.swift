@testable import OpenCaffeine
import XCTest

/// A journal that is there but holds no journal is set aside, the dark displays are lit
/// with the levels they had, and dimming works again.
final class BrightnessCorruptJournalTests: XCTestCase {
    private let displays = FakeDisplays(["a": 0, "b": 0.4])
    private let journal = FakeJournal()
    private let time = ManualTime()
    private lazy var core = BrightnessAgentCore(
        journal: journal, control: displays, clock: { [time] in time.now }, schedule: time.schedule
    )

    private func entry(_ id: String, _ level: Float) -> DimmedDisplay {
        DimmedDisplay(id: id, hardware: "hw-" + id, level: level)
    }

    override func setUp() {
        journal.isCorruptOnDisk = true
    }

    func testAnEmptyJournalDoesNotLeaveRecoveryPending() {
        journal.isCorruptOnDisk = false
        journal.stored = BrightnessJournal(owner: "previous", displays: [])
        core.start()
        time.advance(by: 60)
        XCTAssertFalse(journal.exists)
        XCTAssertEqual(displays.level("b"), 0.4)
    }

    /// Started at login with a corrupt journal: the dark display gets its level from the backup.
    func testTheAgentLightsADarkDisplayWithItsBackedUpLevel() {
        journal.backup = BrightnessJournal(owner: "old", displays: [entry("a", 0.7)])
        core.start()
        time.advance(by: 3)
        XCTAssertEqual(displays.level("a"), 0.7)
        XCTAssertEqual(displays.level("b"), 0.4, "bright ones are left alone")
        XCTAssertEqual(journal.setAsideCount, 1)
        time.advance(by: 60)
        XCTAssertNil(journal.stored, "all bright again")
    }

    func testADarkDisplayWithoutABackupGetsTheFallbackLevel() {
        core.start()
        time.advance(by: 3)
        XCTAssertEqual(displays.level("a"), BrightnessRestoration.fallback)
        XCTAssertEqual(displays.level("b"), 0.4)
    }

    /// The backup has only its twin, which is here and bright: the dark one gets a level too.
    func testTheDarkTwinOfABackedUpDisplayIsLitToo() {
        displays.screens["a"]?.hardware = "twin"
        displays.screens["b"]?.hardware = "twin"
        journal.backup = BrightnessJournal(
            owner: "old", displays: [DimmedDisplay(id: "b", hardware: "twin", level: 0.4)]
        )
        core.start()
        time.advance(by: 60)
        XCTAssertEqual(displays.level("a"), BrightnessRestoration.fallback)
        XCTAssertEqual(displays.level("b"), 0.4)
    }

    /// A monitor that is away keeps its backed-up level for when it is back.
    func testADisplayThatIsAwayKeepsItsBackedUpLevel() {
        displays.screens["a"]?.isOnline = false
        journal.backup = BrightnessJournal(owner: "old", displays: [entry("a", 0.7)])
        core.start()
        time.advance(by: 60)
        XCTAssertEqual(journal.stored?.displays, [entry("a", 0.7)])
        displays.screens["a"]?.isOnline = true
        core.displaysDidChange()
        XCTAssertEqual(displays.level("a"), 0.7)
    }

    /// The claim that finds the journal corrupt is not turned down.
    func testDimmingWorksAgainRightAway() {
        core.connected(1)
        journal.backup = BrightnessJournal(owner: "old", displays: [entry("a", 0.7)])
        XCTAssertTrue(core.arm(owner: "app", generation: 1, displays: [entry("b", 0.4)], by: 1))
        XCTAssertEqual(Set(journal.stored?.displays.map(\.id) ?? []), ["a", "b"])
        XCTAssertEqual(journal.setAsideCount, 1)
    }

    /// If it can't be moved, nothing is written over it, but the displays are lit anyway.
    func testAJournalThatCantBeMovedIsKeptButTheDisplaysAreLit() {
        journal.setAsideFails = true
        core.connected(1)
        XCTAssertFalse(core.arm(owner: "app", generation: 1, displays: [entry("b", 0.4)], by: 1))
        XCTAssertEqual(displays.level("a"), BrightnessRestoration.fallback)
        XCTAssertTrue(journal.isCorrupt)
    }

    /// Set aside, but the recovered journal can't be written: the displays are lit right away.
    func testARecoveredJournalThatCantBeWrittenStillLightsTheDisplays() {
        journal.saveFails = true
        journal.backup = BrightnessJournal(owner: "old", displays: [entry("a", 0.7)])
        core.start()
        time.advance(by: 3)
        XCTAssertEqual(journal.setAsideCount, 1)
        XCTAssertEqual(displays.level("a"), 0.7)
        XCTAssertEqual(displays.level("b"), 0.4)
    }

    /// A display whose level can't be read is taken as dark: it may be the one left black.
    func testADisplayWithAnUnreadableLevelGetsAnEntryToo() {
        displays.screens["b"]?.isReadable = false
        core.connected(1)
        _ = core.arm(owner: "app", generation: 1, displays: [], by: 1)
        XCTAssertEqual(Set(journal.stored?.displays.map(\.id) ?? []), ["a", "b"])
    }

    /// A journal that can't be read for the moment is no corrupt one: it stays as it is.
    func testAJournalUnreadableForTheMomentIsNotSetAside() {
        journal.isCorruptOnDisk = false
        journal.stored = BrightnessJournal(owner: "old", displays: [entry("a", 0.7)])
        journal.isUnreadable = true
        core.start()
        time.advance(by: 60)
        XCTAssertEqual(journal.setAsideCount, 0)
        XCTAssertEqual(journal.stored?.displays, [entry("a", 0.7)])
    }

    /// The real file: a damaged one is set aside next to it, and the backup is written.
    func testTheFileSetsAsideAndBacksUp() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = BrightnessJournalFile(url: folder.appendingPathComponent(BrightnessJournalFile.name))
        try file.save(BrightnessJournal(owner: "x", displays: [entry("a", 0.7)]))
        try file.save(BrightnessJournal(owner: "x", displays: []))
        XCTAssertFalse(file.exists)
        XCTAssertEqual(file.loadBackup()?.displays, [entry("a", 0.7)], "kept when the journal is emptied")
        try Data("{not json".utf8).write(to: file.url)
        XCTAssertTrue(file.isCorrupt)
        try file.setAside()
        XCTAssertFalse(file.exists)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(kept.contains { $0.hasPrefix(BrightnessJournalFile.name + ".corrupt-") })
    }
}
