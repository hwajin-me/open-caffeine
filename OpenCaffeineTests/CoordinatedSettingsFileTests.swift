@testable import OpenCaffeine
import XCTest

/// The real file coordination, on a temporary folder in place of iCloud Drive.
@MainActor
final class CoordinatedSettingsFileTests: XCTestCase {
    private var settingsFile = SettingsFile(drive: .temporaryDirectory)

    override func setUp() async throws {
        let drive = URL.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: "drive-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        settingsFile = SettingsFile(drive: drive)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: settingsFile.drive)
    }

    private func document(_ key: String) -> SyncDocument {
        var document = SyncDocument()
        document.entries[key] = SyncEntry(
            value: .int(1), modified: SyncTimestamp(milliseconds: 1_800_000_000_000), origin: "a"
        )
        return document
    }

    private func exchange(
        _ file: CoordinatedSettingsFile, _ local: SyncDocument
    ) async -> Result<SyncDocument, SyncProblem> {
        await withCheckedContinuation { continuation in
            file.exchange(local) { continuation.resume(returning: $0) }
        }
    }

    func testWritesAndReads() async throws {
        let file = CoordinatedSettingsFile(file: settingsFile)
        file.start {}
        defer { file.stop() }
        let first = await exchange(file, document("x"))
        XCTAssertEqual(first, .success(document("x")))
        let second = await exchange(file, document("y"))
        XCTAssertEqual(try second.get().entries.keys.sorted(), ["x", "y"])
        XCTAssertEqual(try SyncDocument(data: Data(contentsOf: settingsFile.url)), try second.get())
    }

    func testReportsProblems() async throws {
        try FileManager.default.removeItem(at: settingsFile.drive)
        let result = await exchange(CoordinatedSettingsFile(file: settingsFile), document("x"))
        XCTAssertEqual(result, .failure(.driveOff))
    }

    /// Each time: the folder appears, the file changes, the file and then the folder go.
    func testNoticesWhatOthersDo() async throws {
        let watching = CoordinatedSettingsFile(file: settingsFile)
        let other = CoordinatedSettingsFile(file: settingsFile)
        let events = Events()
        watching.start { events.happened = true }
        defer { watching.stop() }
        // Presenters are added in the background.
        _ = await exchange(watching, SyncDocument())

        _ = await exchange(other, document("x"))
        await events.next("The file appeared")
        _ = await exchange(other, document("y"))
        await events.next("The file changed")
        try remove(settingsFile.url)
        await events.next("The file was deleted")
        _ = await exchange(other, document("x"))
        await events.next("The file came back")
        try remove(settingsFile.folder)
        await events.next("The folder was deleted")
        _ = await exchange(other, document("x"))
        await events.next("The folder came back")
    }

    /// The app's own path end to end: two Macs sharing one folder.
    func testTwoMacsThroughOneFolder() async throws {
        let stores = ["a", "b"].map { TestDefaults(name: "\(TestDefaults.suiteName).\($0)") }
        defer { stores.forEach { $0.remove() } }
        let macs = stores.map { store in
            let settings = AppSettings(defaults: store.defaults)
            settings.syncWithICloud = true
            let sync = SettingsSync(
                settings: settings,
                synced: SyncedSetting.all(settings: settings, defaults: store.defaults, hotKey: FakeHotKeyStore()),
                file: CoordinatedSettingsFile(file: settingsFile),
                store: SyncStateStore(defaults: store.defaults),
                schedule: { delay, work in
                    nonisolated(unsafe) let work = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { work() }
                }
            )
            sync.start()
            return (settings: settings, sync: sync)
        }
        try await Task.sleep(for: .seconds(1))
        macs[0].settings.appearanceMode = .dark
        await waitUntil { macs[1].settings.appearanceMode == .dark }
        macs[1].settings.appearanceMode = .light
        macs[1].settings.sleepBelowBatteryPercent = 20
        await waitUntil { macs[0].settings.appearanceMode == .light }
        XCTAssertEqual(macs[0].settings.sleepBelowBatteryPercent, 20)

        // Both settle: the file stops changing.
        try await Task.sleep(for: .seconds(2))
        let modified = try settingsFile.url.resourceValues(forKeys: [.contentModificationDateKey])
        try await Task.sleep(for: .seconds(2))
        var url = settingsFile.url
        url.removeAllCachedResourceValues()
        XCTAssertEqual(
            try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
            modified.contentModificationDate
        )

        // Deleted in Finder: made again, with nothing lost.
        try remove(settingsFile.folder)
        await waitUntil { FileManager.default.fileExists(atPath: self.settingsFile.url.path) }
        XCTAssertEqual(macs.map(\.settings.appearanceMode), [.light, .light])
        macs.forEach { $0.settings.syncWithICloud = false }
        await waitUntil { macs.allSatisfy { $0.sync.status == .off } }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, line: UInt = #line) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(condition(), "Timed out", line: line)
    }

    private func remove(_ url: URL) throws {
        var failure: NSError?, result = Result<Void, Error>.success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &failure) { url in
            result = Result { try FileManager.default.removeItem(at: url) }
        }
        if let failure { throw failure }
        try result.get()
    }

    @MainActor
    private final class Events {
        var happened = false

        /// Waits for at least one event, then for things to go quiet.
        func next(_ what: String) async {
            for _ in 0..<50 where !happened { try? await Task.sleep(for: .milliseconds(100)) }
            XCTAssertTrue(happened, what)
            try? await Task.sleep(for: .milliseconds(300))
            happened = false
        }
    }
}
