import Foundation
import os

/// `SettingsFile` behind file coordination, so reads and writes take turns with iCloud
/// and with other apps. All file work, waiting included, happens off the main thread.
/// The decisions are in `SettingsFile`, `SyncDocument` and `SettingsSync`.
@MainActor
final class CoordinatedSettingsFile: SettingsFileSyncing {
    private let file: SettingsFile
    private let queue: OperationQueue
    private let watcher: SettingsFileWatcher
    private var coordinator: NSFileCoordinator?
    private var identityObserver: NSObjectProtocol?

    init(file: SettingsFile) {
        self.file = file
        watcher = SettingsFileWatcher(file: file)
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
    }

    func start(onChange: @escaping @MainActor @Sendable () -> Void) {
        queue.addOperation { [watcher] in
            watcher.start { DispatchQueue.main.async(execute: onChange) }
        }
        // Signed in or out of iCloud, or iCloud Drive turned on or off.
        identityObserver = NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated(onChange) }
    }

    func stop() {
        coordinator?.cancel()
        coordinator = nil
        identityObserver.map(NotificationCenter.default.removeObserver)
        identityObserver = nil
        queue.addOperation { [watcher] in watcher.stop() }
    }

    func exchange(
        _ local: SyncDocument, completion: @escaping @MainActor (Result<SyncDocument, SyncProblem>) -> Void
    ) {
        // Unsafe only in name: the uses below come one after the other, and `cancel` may
        // be called from any thread.
        nonisolated(unsafe) let coordinator = NSFileCoordinator()
        self.coordinator = coordinator
        let file = file, queue = queue, watcher = watcher
        let finish: @Sendable (Result<SyncDocument, Error>) -> Void = { result in
            // The folder or the file may be new.
            watcher.update()
            DispatchQueue.main.async { completion(result.mapError(SyncProblem.init)) }
        }
        queue.addOperation {
            do { try file.checkDrive() } catch { return finish(.failure(error)) }
            // Before reading, so a change right after it isn't missed.
            watcher.update()
            // A coordinated read first has iCloud download the file, if it isn't on this
            // Mac. It is usually all there is to do: most passes change nothing.
            coordinator.coordinate(with: [.readingIntent(with: file.url)], queue: queue) { error in
                do {
                    if let error { throw error }
                    let merge = try file.merge(local)
                    guard !merge.isDone else { return finish(.success(merge.document)) }
                } catch {
                    return finish(.failure(error))
                }
                // Reads the file again: it may have changed before our turn to write.
                let write = NSFileAccessIntent.writingIntent(with: file.url, options: .forMerging)
                coordinator.coordinate(with: [write], queue: queue) { error in
                    finish(Result {
                        if let error { throw error }
                        return try file.update(with: local)
                    })
                }
            }
        }
    }
}

/// Reports changes to the synced file made by anyone, including this app: an extra look
/// at a file that is already up to date does nothing.
///
/// A presenter only hears about an item that existed when it was added. So this watches
/// the file and its folder once they are there, and iCloud Drive itself until then.
/// Every method runs on one serial queue.
private final class SettingsFileWatcher: @unchecked Sendable {
    private let file: SettingsFile
    private var presenters: [ItemPresenter] = []
    private var onChange: (@Sendable () -> Void)?

    init(file: SettingsFile) {
        self.file = file
    }

    func start(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func stop() {
        onChange = nil
        presenters.forEach(NSFileCoordinator.removeFilePresenter)
        presenters = []
    }

    /// Call when the file or its folder may have come or gone.
    func update() {
        guard let onChange else { return }
        let existing = [file.drive, file.folder, file.url].filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
        let wanted = existing.count > 1 ? Array(existing.dropFirst()) : existing
        presenters.removeAll { presenter in
            guard presenter.isGone || !wanted.contains(presenter.item) else { return false }
            NSFileCoordinator.removeFilePresenter(presenter)
            return true
        }
        for url in wanted where !presenters.contains(where: { $0.item == url }) {
            let presenter = ItemPresenter(item: url, file: file, onChange: onChange)
            NSFileCoordinator.addFilePresenter(presenter)
            presenters.append(presenter)
        }
    }
}

private final class ItemPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let item: URL
    let presentedItemOperationQueue = OperationQueue()
    private let file: SettingsFile
    private let onChange: @Sendable () -> Void
    private let gone = OSAllocatedUnfairLock(initialState: false)

    /// Never updated after a move, for example to the Trash: the settings belong at this
    /// path and are written there again.
    var presentedItemURL: URL? { item }
    /// Deleted or moved. This presenter won't hear about a new item at the same path.
    var isGone: Bool { gone.withLock { $0 } }

    init(item: URL, file: SettingsFile, onChange: @escaping @Sendable () -> Void) {
        self.item = item
        self.file = file
        self.onChange = onChange
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    /// Leaves out the rest of the user's iCloud Drive, and the temporary files of a write.
    private func changed(_ url: URL) {
        if [file.folder.path, file.url.path].contains(url.path) { onChange() }
    }

    private func itemIsGone() {
        gone.withLock { $0 = true }
        changed(item)
    }

    func presentedItemDidChange() { changed(item) }
    func presentedItemDidMove(to newURL: URL) { itemIsGone() }
    func presentedItemDidGain(_ version: NSFileVersion) { changed(item) }
    func presentedSubitemDidAppear(at url: URL) { changed(url) }
    func presentedSubitemDidChange(at url: URL) { changed(url) }
    func presentedSubitem(at url: URL, didGain version: NSFileVersion) { changed(url) }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
        changed(oldURL)
        changed(newURL)
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable (Error?) -> Void) {
        completionHandler(nil)
        itemIsGone()
    }

    func accommodatePresentedSubitemDeletion(
        at url: URL, completionHandler: @escaping @Sendable (Error?) -> Void
    ) {
        completionHandler(nil)
        changed(url)
    }
}

extension SettingsSync {
    /// The app's own. Making it touches no files: that waits until sync is on.
    static let shared = SettingsSync(
        settings: .shared,
        synced: SyncedSetting.all(settings: .shared, defaults: .standard, hotKey: ToggleHotKeyStore()),
        file: CoordinatedSettingsFile(file: .iCloudDrive),
        store: SyncStateStore(defaults: .standard),
        schedule: { delay, work in
            let timer = Timer(timeInterval: delay, repeats: false) { _ in work() }
            timer.tolerance = delay / 10
            RunLoop.main.add(timer, forMode: .common)
        }
    )
}

extension SettingsFile {
    /// `~/Library/Mobile Documents/com~apple~CloudDocs`, "iCloud Drive" in Finder. The
    /// app has no iCloud entitlement, so it uses the user's own folder rather than a
    /// container of its own.
    static let iCloudDrive = SettingsFile(
        drive: URL.libraryDirectory.appending(path: "Mobile Documents/com~apple~CloudDocs"),
        isSignedIn: { FileManager.default.ubiquityIdentityToken != nil },
        conflictCopies: { url in
            (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).map { version in
                ConflictCopy(
                    read: { try Data(contentsOf: version.url) },
                    resolve: {
                        version.isResolved = true
                        try? version.remove()
                    }
                )
            }
        }
    )
}
