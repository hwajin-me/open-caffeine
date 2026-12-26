import Combine
@testable import OpenCaffeine
import XCTest

final class FakeHotKeyStore: HotKeyStoring {
    private(set) var writes = 0
    /// Like the user pressing a new hot key in Settings.
    var value: SyncedHotKey? {
        didSet { subject.send() }
    }
    /// A combination that macOS uses itself on this Mac.
    var taken: SyncedHotKey?
    private let subject = PassthroughSubject<Void, Never>()
    var changes: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    func hotKey() -> SyncedHotKey? { value }

    func setHotKey(_ hotKey: SyncedHotKey?) -> Bool {
        if let taken, hotKey == taken { return false }
        writes += 1
        value = hotKey
        return true
    }
}

/// Holds scheduled work until the test lets the time pass.
final class ManualSchedule {
    private(set) var pending: [(delay: TimeInterval, work: () -> Void)] = []

    func add(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        pending.append((delay, work))
    }

    func fire() {
        let due = pending
        pending = []
        due.forEach { $0.work() }
    }
}

/// The real `SettingsFile` on a temporary folder, answering right away or when told to.
@MainActor
final class FolderSettingsFile: SettingsFileSyncing {
    var file: SettingsFile
    var problem: SyncProblem?
    /// While true, exchanges wait for `answer()`, like a slow or offline iCloud.
    var isSlow = false
    private(set) var isWatching = false
    private(set) var exchanges = 0
    private(set) var writes = 0
    private var onChange: (() -> Void)?
    private var onAccountChange: (() -> Void)?
    private var waiting: [() -> Void] = []

    init(file: SettingsFile) { self.file = file }

    func start(
        onChange: @escaping @MainActor @Sendable () -> Void,
        onAccountChange: @escaping @MainActor @Sendable () -> Void
    ) {
        isWatching = true
        self.onChange = onChange
        self.onAccountChange = onAccountChange
    }

    func stop() {
        isWatching = false
        onChange = nil
        onAccountChange = nil
    }

    func exchange(
        _ local: SyncDocument, completion: @escaping @MainActor (Result<SyncDocument, SyncProblem>) -> Void
    ) {
        exchanges += 1
        let work = { [self] in completion(result(local)) }
        if isSlow { waiting.append(work) } else { work() }
    }

    func answer() {
        isSlow = false
        let due = waiting
        waiting = []
        due.forEach { $0() }
    }

    func queuedNotifications() -> () -> Void {
        { [onChange, onAccountChange] in
            onChange?()
            onAccountChange?()
        }
    }

    func fileChanged() { onChange?() }
    func accountChanged() { onAccountChange?() }

    private func result(_ local: SyncDocument) -> Result<SyncDocument, SyncProblem> {
        if let problem { return .failure(problem) }
        return Result {
            try file.checkDrive()
            if try file.merge(local).needsWrite { writes += 1 }
            return try file.update(with: local)
        }.mapError(SyncProblem.init)
    }
}

/// A Mac with its own preferences, its own copy of iCloud Drive and its own clock.
@MainActor
final class SimulatedMac {
    let store: TestDefaults
    let settings: AppSettings
    let hotKey = FakeHotKeyStore()
    let schedule = ManualSchedule()
    let file: FolderSettingsFile
    let conditions = FakeConditions()
    private var launched: SettingsSync?
    private var engine: ProfileEngine?
    var profiles: ProfileEngine {
        guard let engine else { preconditionFailure("Not launched") }
        return engine
    }
    var sync: SettingsSync {
        guard let launched else { preconditionFailure("Not launched") }
        return launched
    }
    var clock: TimeInterval
    private let name: String
    /// The hardware's: the same for a Mac set up again with new preferences.
    private let device: String
    private let conflicts = Conflicts()

    final class Conflicts {
        var data: [Data] = []
        var resolved = 0
    }

    init(_ name: String, device: String? = nil, in folder: URL, clock: TimeInterval = 1_800_000_000) throws {
        self.name = name
        self.device = device ?? name
        self.clock = clock
        store = TestDefaults(name: "\(TestDefaults.suiteName).\(name)")
        settings = AppSettings(defaults: store.defaults)
        let drive = folder.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        let conflicts = conflicts
        file = FolderSettingsFile(file: SettingsFile(drive: drive, conflictCopies: { _ in
            conflicts.data.map { data in
                ConflictCopy(read: { data }, resolve: {
                    conflicts.data.removeAll { $0 == data }
                    conflicts.resolved += 1
                })
            }
        }))
        relaunch()
    }

    /// A new process: only the preferences and the files are left.
    func relaunch() {
        let engine = ProfileEngine(
            settings: settings, sources: conditions, device: device, tick: { _, _ in AnyCancellable {} }
        )
        engine.reload()
        self.engine = engine
        launched = SettingsSync(
            settings: settings,
            synced: SyncedSetting.all(settings: settings, defaults: store.defaults, hotKey: hotKey),
            hotKeyChanges: hotKey.changes,
            file: file,
            store: SyncStateStore(defaults: store.defaults),
            now: { [unowned self] in Date(timeIntervalSince1970: self.clock) },
            newOrigin: { [name] in name },
            device: device,
            deviceName: { [name] in "Mac \(name)" },
            profiles: ProfileHooks(
                inUse: { !engine.library.profiles.isEmpty },
                active: { engine.active },
                adoptLegacy: { engine.adoptLegacy($0) }
            ),
            schedule: { [schedule] in schedule.add($0, $1) }
        )
        sync.settingsDidChange()
    }

    func turnOn() {
        settings.syncWithICloud = true
        sync.settingsDidChange()
    }

    func turnOff() {
        settings.syncWithICloud = false
        sync.settingsDidChange()
    }

    /// The user changes settings, and the quiet time passes.
    func edit(_ change: (SimulatedMac) -> Void) {
        clock += 10
        change(self)
        profiles.settingsDidChange()
        sync.settingsDidChange()
        schedule.fire()
    }

    /// The user edits profiles in Settings, and the quiet time passes.
    func editProfiles(_ change: (ProfileEngine) -> Void) {
        clock += 10
        change(profiles)
        sync.settingsDidChange()
        schedule.fire()
    }

    var fileText: String? { try? String(contentsOf: file.file.url, encoding: .utf8) }
    var resolvedConflicts: Int { conflicts.resolved }

    func document() throws -> SyncDocument { try SyncDocument(data: Data(contentsOf: file.file.url)) }

    func writeFile(_ text: String) throws {
        try FileManager.default.createDirectory(at: file.file.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file.file.url)
    }

    /// iCloud delivers the other Mac's file, replacing this one's copy.
    func receiveFile(from other: SimulatedMac) throws {
        try writeFile(XCTUnwrap(other.fileText))
        file.fileChanged()
        profiles.settingsDidChange()
    }

    /// Both Macs changed the file: iCloud keeps this one's and adds the other as a conflict.
    func receiveConflict(from other: SimulatedMac) throws {
        addConflict(try XCTUnwrap(other.fileText))
        file.fileChanged()
    }

    func addConflict(_ text: String) {
        conflicts.data.append(Data(text.utf8))
    }
}

/// For tests with two Macs, with their own preferences, files and clocks. Nothing here
/// touches iCloud.
@MainActor
class SimulatedMacTestCase: XCTestCase {
    private var folder = URL.temporaryDirectory
    private var macs: [SimulatedMac] = []

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        macs.forEach { $0.store.remove() }
        macs = []
        try FileManager.default.removeItem(at: folder)
    }

    func makeMac(_ name: String, device: String? = nil, clock: TimeInterval = 1_800_000_000) throws -> SimulatedMac {
        let mac = try SimulatedMac(name, device: device, in: folder, clock: clock)
        macs.append(mac)
        return mac
    }

    /// Two Macs already in step, with the same file.
    func makeSyncedPair(clockOfB: TimeInterval = 1_800_000_000) throws -> (SimulatedMac, SimulatedMac) {
        let first = try makeMac("a"), second = try makeMac("b", clock: clockOfB)
        first.settings.appearanceMode = .light
        first.turnOn()
        try second.writeFile(XCTUnwrap(first.fileText))
        second.turnOn()
        return (first, second)
    }

    /// Passes the file back and forth until neither Mac changes it.
    func settle(_ first: SimulatedMac, _ second: SimulatedMac) throws {
        for _ in 0..<3 {
            try second.receiveFile(from: first)
            try first.receiveFile(from: second)
        }
        XCTAssertEqual(first.fileText, second.fileText)
        let writes = first.file.writes + second.file.writes
        try second.receiveFile(from: first)
        try first.receiveFile(from: second)
        first.schedule.fire()
        second.schedule.fire()
        XCTAssertEqual(first.file.writes + second.file.writes, writes, "The Macs keep rewriting the file")
    }
}
