import Foundation
import os.log

/// A session to go on with after Sparkle relaunched the app.
struct ResumableSession: Codable, Equatable {
    var duration: CaffeineDuration
    /// How long it has been running, in real time.
    var elapsed: TimeInterval
}

/// Carries a running session over an update, once.
///
/// The record is written only when Sparkle is relaunching the app, and reading it
/// deletes it, so a normal quit, a crash or a later launch never brings a session
/// back. It counts in real time that keeps running during sleep and ignores the date;
/// that clock starts over at boot, hence the boot's ID in the record.
struct SessionResumeStore {
    /// An update takes seconds. After this long nobody expects the session back.
    static let maxAge: TimeInterval = 600

    private struct Record: Codable {
        var boot: String
        var savedAt: TimeInterval
        var session: ResumableSession
    }

    let url: URL
    let boot: String
    let clock: () -> TimeInterval
    private let log = Logger(subsystem: "com.opencaffeine", category: "session")

    init(url: URL, boot: String, clock: @escaping () -> TimeInterval) {
        self.url = url
        self.boot = boot
        self.clock = clock
    }

    func save(_ session: ResumableSession?) {
        guard let session else {
            // A later relaunch request can supersede one made while the session was active.
            _ = unlink(url.path)
            return
        }
        do {
            let files = FileManager.default
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let record = Record(boot: boot, savedAt: clock(), session: session)
            try JSONEncoder().encode(record).write(to: url, options: .atomic)
        } catch {
            log.error("Session won't survive the update: \(String(describing: error), privacy: .public)")
        }
    }

    /// The session to go on with, if there is one and it hasn't run out meanwhile.
    func take() -> ResumableSession? {
        // Consume the single file before reading. Never recursively remove a directory here.
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard unlink(url.path) == 0,
              let data = try? handle.read(upToCount: 4097), data.count <= 4096,
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.boot == boot, record.session.elapsed >= 0 else { return nil }
        let age = clock() - record.savedAt
        guard (0...Self.maxAge).contains(age) else { return nil }
        var session = record.session
        session.elapsed += age
        if let length = session.duration.timeInterval, length > CaffeineSession.maxLength || session.elapsed >= length {
            return nil
        }
        return session
    }
}
