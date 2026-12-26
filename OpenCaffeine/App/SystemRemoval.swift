import AppKit
import ServiceManagement
import UserNotifications

/// `RemovalActions` on the real system, in the app or in the command-line mode. Thin
/// shell (excluded from the coverage gate); the order and the rules are `AppRemoval`'s.
final class SystemRemoval: RemovalActions {
    /// For the iCloud settings sync: turn it off on this Mac before this returns, and keep
    /// the synced file, which other Macs use. It runs before the settings are deleted, so
    /// the deletion never reaches iCloud. The command-line mode needs nothing here: it
    /// first makes the app quit and doesn't sync itself.
    var beforeDeletingSettings: () -> Void = {}

    /// What only the running app can do; the command-line mode has no session.
    var endRunningSession: () -> Void = {}
    var resumeAfterFailure: () -> Void = {}
    private var confirmUnavailableDisplays: () -> Bool = { false }

    private let helper: LidSleepHelperClient = {
        let client = LidSleepHelperClient()
        client.isRemoving = true
        return client
    }()
    private let bundleID = Bundle.main.bundleIdentifier ?? "com.opencaffeine.OpenCaffeine"

    /// Runs `mode` without any UI and returns the exit status. 0 also when there was
    /// nothing to do; anything else stops Homebrew before it deletes the app.
    static func run(_ mode: CommandLineMode) -> Int32 {
        guard let scope = mode.scope(ancestors: ancestorCommandLines) else {
            print("Open Caffeine: not an uninstall, so keeping the lid helper and login item.")
            return 0
        }
        switch AppRemoval(actions: SystemRemoval(), wait: spin).run(scope) {
        case .done(let problems):
            problems.forEach { print("Open Caffeine: not removed: \($0)") }
            return problems.isEmpty ? 0 : 1
        case let failure:
            print(failure.recoveryMessage)
        }
        return 1
    }

    /// "Remove Open Caffeine…", from the running app: on success the app is gone and exits.
    /// - Parameter ownBundle: This app's bundle where it is now, found by identity: `nil`
    ///   when it is in the Trash already or gone. Never the path it started from, where
    ///   another copy may be by now.
    @MainActor
    static func removeFromApp(_ actions: SystemRemoval, ownBundle: @escaping () -> URL?) {
        actions.confirmUnavailableDisplays = { RemovalPrompt.confirmUnavailableDisplays() }
        let outcome = RemovalPrompt.showProgress {
            AppRemoval(actions: actions, wait: spin).run(.everything)
        }
        switch outcome {
        case .done(let problems):
            var leftovers = problems
            if let bundle = ownBundle() {
                do {
                    try FileManager.default.trashItem(at: bundle, resultingItemURL: nil)
                } catch {
                    leftovers.append("Move \(bundle.path) to the Trash. \(error.localizedDescription)")
                }
            }
            if !leftovers.isEmpty {
                RemovalPrompt.show("Some items remain on this Mac", leftovers.joined(separator: "\n\n"))
            }
            exit(0)  // Normal termination would write settings again.
        case let failure:
            if failure != .appStillRunning { actions.resumeAfterFailure() }
            RemovalPrompt.show("Open Caffeine wasn't removed", failure.recoveryMessage)
        }
    }

    static func spin(for delay: TimeInterval) {
        let end = Date(timeIntervalSinceNow: delay)
        RunLoop.current.run(until: end)
        Thread.sleep(until: end)
    }

    func quitOtherCopies() -> Bool {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != getpid() }
        func wait(upTo limit: TimeInterval) -> Bool {
            let end = Date(timeIntervalSinceNow: limit)
            while others.contains(where: { kill($0.processIdentifier, 0) == 0 }) {
                guard Date() < end else { return false }
                Self.spin(for: 0.1)
            }
            return true
        }
        others.forEach { $0.terminate() }
        if wait(upTo: 10) { return true }
        // Safe even now: the guard and the helper clean up after a killed app.
        others.forEach { $0.forceTerminate() }
        return wait(upTo: 5)
    }

    func endSession() { endRunningSession() }

    func canFinishBrightnessRecovery() -> Bool {
        AppRemoval.canLeaveDisplays(
            journal: BrightnessJournalFile(url: AppFiles.brightnessJournal),
            control: DisplayServicesBrightness(), confirm: confirmUnavailableDisplays
        )
    }

    func restoreBrightness() {
        // The agent does the same as soon as the app is gone; this also works without one.
        let restorer = BrightnessRestorer(
            journal: BrightnessJournalFile(url: AppFiles.brightnessJournal),
            control: DisplayServicesBrightness(),
            schedule: scheduleOnMainRunLoop
        )
        restorer.start()
        let end = Date(timeIntervalSinceNow: 8)
        while restorer.isActive, Date() < end { Self.spin(for: 0.1) }
        restorer.cancel()
    }

    var sleepMayBeDisabled: Bool { FileManager.default.fileExists(atPath: LidSleepHelper.marker.path) }

    func askHelperToRestoreSleep() {
        helper.forgetLoggedOutUsers { _ in }  // it may hold sleep by itself
        helper.setSleepDisabled(false) { _ in }
    }

    func unregisterHelper() throws {
        // The helper may still own Screen Sharing's relock or a logged-out sleep hold.
        // Recheck its files even after a reply. A stale helper can fail silently.
        var confirmed: Bool? = true
        if helperSettingsExist && helper.isApproved {
            confirmed = nil
            helper.forgetLoggedOutUsers { confirmed = $0 }
            let end = Date(timeIntervalSinceNow: 5)
            while confirmed == nil, Date() < end { Self.spin(for: 0.1) }
        }
        guard confirmed == true, !helperSettingsExist, !sleepMayBeDisabled else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Sleep or Screen Sharing settings still need the lid helper. "
                    + "Allow it in System Settings › General › Login Items, or reinstall it in Settings › Maintenance.",
            ])
        }
        try helper.unregister()
    }

    private var helperSettingsExist: Bool {
        [LidSleepHelper.loggedOutUsers, LidSleepHelper.noRelockUsers, LidSleepHelper.noRelockOwned]
            .contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    func unregisterLoginItem() throws {
        if SMAppService.mainApp.state != .notRegistered { try SMAppService.mainApp.unregister() }
    }

    func unregisterBrightnessGuard() throws { try BrightnessAgentRegistration().unregisterNow() }

    func detachSyncedSettings() { beforeDeletingSettings() }

    func removeNotifications() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func deleteSettings() {
        UserDefaults.standard.removePersistentDomain(forName: bundleID)
        CFPreferencesAppSynchronize(bundleID as CFString)
    }

    func deleteFiles() throws {
        try RemovalFiles.delete(in: .libraryDirectory, bundleID: bundleID)
    }

    /// The command lines of the processes above this one, nearest first.
    private static func ancestorCommandLines() -> [String] {
        var found: [String] = []
        var pid = getppid()
        while pid > 1, found.count < 10 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/ps")
            process.arguments = ["-ww", "-o", "ppid=,command=", "-p", String(pid)]
            let output = Pipe()
            process.standardOutput = output
            guard (try? process.run()) != nil else { break }
            let text = String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let parts = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, let parent = pid_t(parts[0]) else { break }
            found.append(String(parts[1]))
            pid = parent
        }
        return found
    }
}

private extension AppRemoval.Outcome {
    var recoveryMessage: String {
        switch self {
        case .appStillRunning: "Another copy of Open Caffeine is still running. Quit it and try again."
        case .sleepStillDisabled: "Mac sleep hasn't been restored yet. Restart your Mac and try again."
        case .brightnessPending:
            "Brightness recovery is still pending. Wake or reconnect your displays, then try again. "
                + "Open Caffeine kept the brightness guard and saved levels."
        case .incomplete(let problems):
            problems.joined(separator: "\n") + "\n\nYour settings are still here. Try removing Open Caffeine again."
        case .done: ""
        }
    }
}

/// The questions and answers around "Remove Open Caffeine…".
@MainActor
enum RemovalPrompt {
    /// Avoid a flash on a quick removal. The bounded waits pump this run loop.
    static func showProgress(_ work: () -> AppRemoval.Outcome) -> AppRemoval.Outcome {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 86),
            styleMask: [.titled], backing: .buffered, defer: true
        )
        panel.title = "Removing Open Caffeine"
        panel.isReleasedWhenClosed = false
        let spinner = NSProgressIndicator(frame: NSRect(x: 20, y: 27, width: 32, height: 32))
        spinner.style = .spinning
        let label = NSTextField(wrappingLabelWithString: "Restoring system settings and removing local items…")
        label.frame = NSRect(x: 68, y: 20, width: 270, height: 44)
        panel.contentView?.addSubview(spinner)
        panel.contentView?.addSubview(label)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { _ in
            MainActor.assumeIsolated {
                panel.center()
                panel.orderFront(nil)
                spinner.startAnimation(nil)
            }
        }
        defer {
            timer.invalidate()
            spinner.stopAnimation(nil)
            panel.close()
        }
        return work()
    }

    static func confirmUnavailableDisplays() -> Bool {
        FrontPresenter.runModal(unavailableDisplaysAlert()) == .alertSecondButtonReturn
    }

    static func unavailableDisplaysAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some displays are unavailable"
        alert.informativeText = """
        Wake or reconnect them before removing Open Caffeine to restore brightness. \
        If you no longer have them, you can remove the app now. Their saved brightness levels \
        will be deleted and those displays may stay dark.
        """
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Remove Anyway").hasDestructiveAction = true
        return alert
    }

    static func waitForHelper() {
        show("The lid helper is installing", "Wait for installation to finish, then try removing Open Caffeine again.")
    }

    static func confirm() -> Bool {
        FrontPresenter.runModal(confirmation()) == .alertSecondButtonReturn
    }

    static func confirmation() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove Open Caffeine from this Mac?"
        alert.informativeText = """
        This ends your session, restores sleep and display brightness, and moves the app to the Trash. \
        It removes the lid helper, brightness guard, login item and settings on this Mac.

        Your other Macs are not affected. If you share settings through iCloud, that copy stays in \
        iCloud Drive › Open Caffeine.
        """
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        return alert
    }

    static func show(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        FrontPresenter.runModal(alert)
    }
}

/// The running app's bundle, followed by identity rather than path, so a move to the
/// Trash shows, and it can be put back where it started.
final class TrashedApp {
    let launchedFrom = Bundle.main.bundleURL
    private let bookmark = try? Bundle.main.bundleURL.bookmarkData()
    private let fileNumber = TrashedApp.fileNumber(of: Bundle.main.bundleURL)

    /// Not when run from a disk image, or by macOS from a hidden copy of a download (App
    /// Translocation): both are read-only, can't be dragged to the Trash, and vanish when
    /// ejected. Sparkle needs no exception: it swaps the bundles only after the app quit.
    var isWatchable: Bool {
        let readOnly = (try? launchedFrom.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? true
        return !readOnly && !launchedFrom.path.contains("/AppTranslocation/")
    }

    var launchFolderExists: Bool {
        FileManager.default.fileExists(atPath: launchedFrom.deletingLastPathComponent().path)
    }

    func currentPath() -> String? { current()?.path ?? (bookmark == nil ? launchedFrom.path : nil) }

    /// This very bundle, if it is still outside the Trash.
    func inPlace() -> URL? {
        let url = current() ?? launchedFrom
        guard BundlePlace(path: url.path) == .inPlace, fileNumber != nil,
              Self.fileNumber(of: url) == fileNumber else { return nil }
        return url
    }

    private static func fileNumber(of url: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? UInt64
    }

    private func current() -> URL? {
        guard let bookmark else { return nil }
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &isStale)
    }

    @MainActor
    func putBack() -> Bool {
        do {
            guard let trashed = current() else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.moveItem(at: trashed, to: launchedFrom)
            return true
        } catch {
            RemovalPrompt.show(
                "Open Caffeine couldn't be put back",
                "Drag it from the Trash to \(launchedFrom.deletingLastPathComponent().path)."
            )
            return false
        }
    }
}

/// The app was dragged to the Trash while it runs (`BundleTrashWatch`).
@MainActor
enum TrashPrompt {
    enum Choice { case removeCompletely, putBack, later }

    static func ask(canPutBack: Bool) -> Choice {
        switch FrontPresenter.runModal(confirmation(canPutBack: canPutBack)) {
        case .alertSecondButtonReturn: return .removeCompletely
        case .alertThirdButtonReturn where canPutBack: return .putBack
        default: return .later
        }
    }

    static func confirmation(canPutBack: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = canPutBack ? "Open Caffeine is in the Trash" : "Open Caffeine was deleted"
        alert.informativeText = """
        Remove Completely also removes the lid helper, brightness guard, login item and settings on \
        this Mac. It restores sleep, brightness and Screen Sharing settings. Your iCloud copy stays in place.
        """
        alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Remove Completely").hasDestructiveAction = true
        if canPutBack { alert.addButton(withTitle: "Put Back") }
        return alert
    }
}
