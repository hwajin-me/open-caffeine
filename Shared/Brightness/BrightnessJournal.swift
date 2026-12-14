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
    /// `nil` when there is nothing to restore.
    func load() -> BrightnessJournal?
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

    func save(_ journal: BrightnessJournal) throws {
        let files = FileManager.default
        if journal.displays.isEmpty {
            if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
            return
        }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written in full next to the old one and then swapped in, so there is never half a journal.
        let draft = url.appendingPathExtension(String(getpid()))
        try JSONEncoder().encode(journal).write(to: draft)
        let handle = try FileHandle(forWritingTo: draft)
        _ = fcntl(handle.fileDescriptor, F_FULLFSYNC)
        try handle.close()
        guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
