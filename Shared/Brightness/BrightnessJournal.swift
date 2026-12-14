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
    /// Once this returns the journal survives a crash or power cut. An empty one is removed.
    func save(_ journal: BrightnessJournal) throws
}

/// Written by the agent only, or by the app while there is no agent.
struct BrightnessJournalFile: BrightnessJournalStoring {
    static let name = "dimmed-displays.json"

    let url: URL

    func load() -> BrightnessJournal? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(BrightnessJournal.self, from: data)
    }

    var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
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
        try JSONEncoder().encode(journal).write(to: draft)
        try Self.flush(draft)
        guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        try Self.flush(url.deletingLastPathComponent())  // the rename itself
    }

    /// To the disk itself, not its cache. A journal that might not survive a power cut
    /// must not let a display go dark, so a failure is thrown.
    ///
    /// - Parameters: fullSync, sync: The system calls, replaceable to try out failures.
    static func flush(
        _ url: URL,
        fullSync: (Int32) -> Int32 = { fcntl($0, F_FULLFSYNC) },
        sync: (Int32) -> Int32 = { fsync($0) }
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
