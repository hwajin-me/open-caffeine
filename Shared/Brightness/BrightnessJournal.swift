import Foundation

/// A display Open Caffeine darkened, and the brightness it had before.
struct DimmedDisplay: Codable, Equatable {
    /// macOS's UUID for the display.
    var id: String
    /// Vendor, model and serial number: finds a display that comes back under another
    /// UUID, for example on another port.
    let hardware: String
    let level: Float
}

/// The displays to give their brightness back, kept on disk because a darkened
/// display stays dark when the process that darkened it is gone.
struct BrightnessJournal: Codable, Equatable {
    /// The launch of the app it was written for.
    var owner: String
    /// Counts the claims of that launch.
    var generation = 0
    var displays: [DimmedDisplay]
}

protocol BrightnessJournalStoring {
    /// `nil` when there is nothing to restore, or nothing that can be read.
    func load() -> BrightnessJournal?
    /// There is a journal on disk, readable or not. One that exists but didn't load can't
    /// be written over: that would lose what it holds, perhaps the level of a monitor that
    /// is away.
    var exists: Bool { get }
    /// There is a journal on disk and it can be read, but what it holds is no journal (a
    /// damaged file, or one from another version). Unlike one that can't be read for the
    /// moment, nothing will ever be got out of it.
    var isCorrupt: Bool { get }
    /// A copy of the last journal with displays in it: the levels the displays had before
    /// the last dimming. Kept when the journal is emptied, for when it turns out corrupt.
    func loadBackup() -> BrightnessJournal?
    /// Moves a corrupt journal out of the way, kept next to it for a look later.
    func setAside() throws
    /// Once this returns the journal survives a crash or power cut. An empty one is removed.
    func save(_ journal: BrightnessJournal) throws
}

/// Written by the agent only, or by the app while there is no agent.
struct BrightnessJournalFile: BrightnessJournalStoring {
    static let name = "dimmed-displays.json"

    let url: URL

    static let backupName = "dimmed-displays.backup.json"

    var backupURL: URL { url.deletingLastPathComponent().appendingPathComponent(Self.backupName) }

    func load() -> BrightnessJournal? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(BrightnessJournal.self, from: data)
    }

    var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    var isCorrupt: Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return (try? JSONDecoder().decode(BrightnessJournal.self, from: data)) == nil
    }

    func loadBackup() -> BrightnessJournal? {
        guard let data = try? Data(contentsOf: backupURL) else { return nil }
        return try? JSONDecoder().decode(BrightnessJournal.self, from: data)
    }

    func setAside() throws {
        let stamp = Int(Date().timeIntervalSince1970)
        try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt-\(stamp)"))
    }

    func save(_ journal: BrightnessJournal) throws {
        let files = FileManager.default
        if journal.displays.isEmpty {
            if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
            return
        }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written in full next to the old one and then swapped in, so there is never half a journal.
        let draft = url.appendingPathExtension(String(getpid()))
        defer { try? files.removeItem(at: draft) }  // gone already once renamed
        let data = try JSONEncoder().encode(journal)
        try data.write(to: draft)
        try Self.flush(draft)
        guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        try Self.flush(url.deletingLastPathComponent())  // the rename itself
        // Best effort: the journal itself is safe already.
        try? data.write(to: backupURL, options: .atomic)
    }

    /// To the disk itself, not its cache. A journal that might not survive a power cut
    /// must not let a display go dark, so a failure is thrown.
    ///
    /// - Parameters: fullSync, sync: The system calls, replaceable to try out failures.
    static func flush(
        _ url: URL,
        fullSync: (Int32) -> Int32 = { fcntl($0, F_FULLFSYNC) },
        sync: (Int32) -> Int32 = fsync
    ) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(descriptor) }
        if fullSync(descriptor) == 0 { return }
        // Only a file system without F_FULLFSYNC gets fsync instead; any other failure counts.
        guard [ENOTSUP, ENOTTY, EINVAL].contains(errno), sync(descriptor) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
