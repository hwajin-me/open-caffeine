import Foundation

/// What a removal does to the running system. The live version is `SystemRemoval`.
protocol RemovalActions: AnyObject {
    /// Quits any other running copy of the app; `false` if one is still there.
    func quitOtherCopies() -> Bool
    func endSession()
    /// Gives dimmed displays their brightness back.
    func restoreBrightness()
    /// A missing display may still have a recovery record after the bounded wait.
    func canFinishBrightnessRecovery() -> Bool
    /// The helper's marker exists: sleep is, or may be, disabled by Open Caffeine.
    var sleepMayBeDisabled: Bool { get }
    /// Starts the helper if necessary, which makes it undo what an earlier run left.
    func askHelperToRestoreSleep()
    func unregisterHelper() throws
    func unregisterLoginItem() throws
    func unregisterBrightnessGuard() throws
    /// Stops syncing settings through iCloud on this Mac *without* touching the synced
    /// copy, which other Macs use. Runs before the settings here are deleted, so that
    /// deleting them can't spread.
    func detachSyncedSettings()
    func removeNotifications()
    func deleteSettings()
    func deleteFiles() throws
}

/// Takes Open Caffeine off this Mac, all but the app bundle itself. Used by "Remove
/// Open Caffeine…" in Settings and by Homebrew (see `CommandLineMode`).
///
/// Sleep comes first: the helper is the only one who can turn it back on, so as long
/// as that isn't confirmed nothing is unregistered and the removal stops.
struct AppRemoval {
    enum Scope {
        /// What would stay active without the app: the helper, the guard and the login item.
        case systemItems
        /// Also settings, files and notifications.
        case everything
    }

    enum Outcome: Equatable {
        /// Only file cleanup can fail after local settings have been detached.
        case done(problems: [String])
        case appStillRunning
        case sleepStillDisabled
        case brightnessPending
        case incomplete([String])
    }

    /// A stopped app's helper restores sleep at once; a hanging `pmset` takes it 8 s.
    static let longestWait: TimeInterval = 20
    private static let step: TimeInterval = 0.25

    let actions: RemovalActions
    /// Lets this much time pass while replies can still arrive.
    let wait: (TimeInterval) -> Void

    func run(_ scope: Scope) -> Outcome {
        guard actions.quitOtherCopies() else { return .appStillRunning }
        actions.endSession()
        actions.restoreBrightness()
        guard sleepIsBack() else { return .sleepStillDisabled }
        guard actions.canFinishBrightnessRecovery() else { return .brightnessPending }

        var problems: [String] = []
        func attempt(_ what: String, _ work: () throws -> Void) {
            do { try work() } catch { problems.append("\(what): \(error.localizedDescription)") }
        }
        attempt("Lid helper", actions.unregisterHelper)
        // Keep the guard, login item and settings intact if the helper still has work.
        guard problems.isEmpty else { return .incomplete(problems) }
        attempt("Login item", actions.unregisterLoginItem)
        attempt("Brightness guard", actions.unregisterBrightnessGuard)
        guard problems.isEmpty else { return .incomplete(problems) }
        if scope == .everything {
            actions.detachSyncedSettings()
            actions.removeNotifications()
            actions.deleteSettings()  // first, or macOS may write the file back
            attempt("Files", actions.deleteFiles)
        }
        return .done(problems: problems)
    }

    /// Only the interactive remover can ask about a display the owner no longer
    /// has. A new port can change its UUID, so also compare the hardware identity.
    static func canLeaveDisplays(
        journal: BrightnessJournalStoring, control: BrightnessControlling, confirm: () -> Bool
    ) -> Bool {
        guard journal.exists else { return true }
        guard let saved = journal.load(), !saved.displays.isEmpty else { return false }
        func allUnavailable() -> Bool {
            !control.displays().contains { online in
                saved.displays.contains { $0.id == online.id || $0.hardware == online.hardware }
            }
        }
        guard allUnavailable(), confirm() else { return false }
        // A monitor may have appeared while the alert was open.
        return !journal.exists || (journal.load() == saved && allUnavailable())
    }

    private func sleepIsBack() -> Bool {
        guard actions.sleepMayBeDisabled else { return true }
        actions.askHelperToRestoreSleep()
        var waited: TimeInterval = 0
        while actions.sleepMayBeDisabled {
            guard waited < Self.longestWait else { return false }
            wait(Self.step)
            waited += Self.step
        }
        return true
    }
}

/// The files Open Caffeine, or macOS on its behalf, keeps in the user's Library. The
/// iCloud copy of the settings is deliberately not among them.
enum RemovalFiles {
    static func urls(in library: URL, bundleID: String) -> [URL] {
        [
            "Application Support/\(bundleID)",
            "Caches/\(bundleID)",
            "HTTPStorages/\(bundleID)",
            "HTTPStorages/\(bundleID).binarycookies",
            "Saved Application State/\(bundleID).savedState",
            "Preferences/\(bundleID).plist",
        ].map { library.appending(path: $0) }
    }

    /// Deletes what is there; tries everything before reporting the first failure.
    static func delete(in library: URL, bundleID: String) throws {
        var failure: Error?
        for url in urls(in: library, bundleID: bundleID) where FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.removeItem(at: url) } catch { failure = failure ?? error }
        }
        if let failure { throw failure }
    }
}
