import Foundation

/// Another version of the file that iCloud kept because two Macs changed it at once.
struct ConflictCopy {
    let read: () throws -> Data
    /// Tells iCloud it has been dealt with, and removes it.
    let resolve: () -> Void
}

/// Reads, merges and writes the synced file. Knows nothing about who else has the file
/// open: callers coordinate access, and stay off the main thread.
struct SettingsFile {
    static let folderName = "Open Caffeine"
    static let fileName = "Settings.json"

    /// The iCloud Drive folder. It is never created: without it, iCloud Drive is off.
    let drive: URL
    var isSignedIn: () -> Bool = { true }
    var conflictCopies: (URL) -> [ConflictCopy] = { _ in [] }

    var folder: URL { drive.appending(path: Self.folderName, directoryHint: .isDirectory) }
    var url: URL { folder.appending(path: Self.fileName, directoryHint: .notDirectory) }

    struct Merge {
        let document: SyncDocument
        /// The file doesn't say what `document` says.
        let needsWrite: Bool
        let handledCopies: [ConflictCopy]

        var isDone: Bool { !needsWrite && handledCopies.isEmpty }
    }

    func checkDrive() throws {
        guard isSignedIn() else { throw SyncProblem.driveOff }
        do {
            _ = try FileManager.default.attributesOfItem(atPath: drive.path)
        } catch CocoaError.fileReadNoSuchFile {
            throw SyncProblem.driveOff
        }
    }

    /// What the file, its conflict copies and `local` say together. Changes nothing.
    func merge(_ local: SyncDocument) throws -> Merge {
        let file = try read().flatMap(parse)
        var document = file ?? SyncDocument()
        var handledCopies: [ConflictCopy] = []
        for copy in conflictCopies(url) {
            // One that isn't on this Mac yet stays, and is merged once it is.
            guard let data = try? copy.read() else { continue }
            if let other = try parse(data) { document = document.merged(with: other) }
            handledCopies.append(copy)
        }
        document = document.merged(with: local)
        return Merge(
            document: document,
            needsWrite: document != file ?? SyncDocument(),
            handledCopies: handledCopies
        )
    }

    /// Merges and writes the result, if that changes the file. Makes the folder and
    /// the file again if someone deleted them.
    func update(with local: SyncDocument) throws -> SyncDocument {
        let merge = try merge(local)
        if merge.needsWrite {
            try checkDrive()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try merge.document.data().write(to: url, options: .atomic)
        }
        // Only now: until the merged file is written, the copies are the only record.
        merge.handledCopies.forEach { $0.resolve() }
        return merge.document
    }

    /// Reads no more of a file than it takes for `SyncDocument` to refuse it as too large.
    static func contents(of url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: SyncDocument.maxBytes + 1) ?? Data()
    }

    /// `nil` if there is no file. Never mistakes a file that is only in iCloud for a
    /// missing one: that would replace it.
    private func read() throws -> Data? {
        do {
            return try Self.contents(of: url)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            let placeholder = folder.appending(path: ".\(Self.fileName).icloud")
            guard FileManager.default.fileExists(atPath: placeholder.path) else { return nil }
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw SyncProblem.notDownloaded
        }
    }

    /// `nil` for a damaged file. It is replaced as soon as this Mac has settings to write:
    /// every syncing Mac remembers them. With nothing to write it is left to the others.
    private func parse(_ data: Data) throws -> SyncDocument? {
        do {
            return try SyncDocument(data: data)
        } catch SyncDocument.FormatError.damaged {
            return nil
        }
    }
}
