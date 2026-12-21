import Foundation

/// Where the running app's bundle is now.
enum BundlePlace: Equatable {
    case inPlace
    /// Dragged to the Trash: it can still be put back.
    case inTrash
    /// The Trash was emptied, or it can't be found any more.
    case gone

    /// - Parameter path: The bundle's path now, followed by file identity; `nil` if
    ///   it can't be found.
    init(path: String?) {
        guard let path else {
            self = .gone
            return
        }
        let components = (path as NSString).pathComponents
        // ~/.Trash, or /Volumes/…/.Trashes/<uid> on another volume.
        self = components.contains(".Trash") || components.contains(".Trashes") ? .inTrash : .inPlace
    }
}

/// Notices the app being dragged to the Trash while it runs. A deleted app would leave
/// its root lid helper, login item and settings behind, so the user is asked once
/// whether to remove all of it, or to put the app back.
final class BundleTrashWatch {
    static let interval: TimeInterval = 10

    private let locate: () -> String?
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    /// Not over another alert, or while a menu is open: it asks next time instead.
    private let canAsk: () -> Bool
    /// The folder it started from is still there. Gone with it is an ejected disk or
    /// volume, not a deletion.
    private let launchFolderExists: () -> Bool
    private let onTrashed: (BundlePlace) -> Void
    /// Told once for each time it leaves its place.
    private var told = false
    private var isRunning = false

    init(
        locate: @escaping () -> String?,
        schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
        canAsk: @escaping () -> Bool = { true },
        launchFolderExists: @escaping () -> Bool = { true },
        onTrashed: @escaping (BundlePlace) -> Void
    ) {
        self.launchFolderExists = launchFolderExists
        self.locate = locate
        self.schedule = schedule
        self.canAsk = canAsk
        self.onTrashed = onTrashed
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        tick()
    }

    /// Also when the app becomes active: the user may have just dragged it.
    func check() {
        let place = BundlePlace(path: locate())
        guard place != .inPlace, place == .inTrash || launchFolderExists() else {
            told = false  // put back: a next time counts again
            return
        }
        guard !told, canAsk() else { return }
        told = true
        onTrashed(place)
    }

    private func tick() {
        check()
        schedule(Self.interval) { [weak self] in self?.tick() }
    }
}
