import AppKit
import os.log

// Live, OS-touching implementations behind `DisplayDimmer` and `BrightnessDimmer`:
// thin shells, excluded from the coverage gate. Hardware brightness is in
// Shared/Brightness/DisplayServicesBrightness.swift, where the guard can use it too.

extension IdleTime {
    /// What people do with a mouse, trackpad, tablet or keyboard: buttons, movement,
    /// keys, media keys, scrolling and gestures. Not "any event", which would include
    /// whatever else the system posts.
    private static let inputTypes = [1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 14, 22, 23, 24, 25, 26, 27, 29]
        .compactMap(CGEventType.init(rawValue:))

    /// Reads counters macOS keeps anyway: sees no keystrokes, so needs no permission.
    static func current() -> IdleTime {
        func idle(_ state: CGEventSourceStateID) -> TimeInterval {
            inputTypes.map { CGEventSource.secondsSinceLastEventType(state, eventType: $0) }.min() ?? 0
        }
        return IdleTime(hardware: idle(.hidSystemState), session: idle(.combinedSessionState))
    }
}

/// An opaque black window per screen, above everything including the menu bar and
/// full-screen apps. Clicks go through it, and it vanishes with the process.
final class BlackScreenCover: ScreenCovering {
    private typealias WatcherPresent = @convention(c) () -> Bool
    /// Private, but long-standing. If it is ever gone, screens count as not watched.
    private static let watcherPresent: WatcherPresent? = dlopen(
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY
    ).flatMap { dlsym($0, "SLSIsScreenWatcherPresent") }.map { unsafeBitCast($0, to: WatcherPresent.self) }

    private var windows: [NSWindow] = []

    var isScreenWatched: Bool { Self.watcherPresent?() ?? false }

    func show() {
        MainActor.assumeIsolated {
            let old = windows
            windows = NSScreen.screens.map(Self.makeWindow)
            windows.forEach { $0.orderFrontRegardless() }
            old.forEach { $0.orderOut(nil) }
        }
    }

    func hide() {
        MainActor.assumeIsolated {
            windows.forEach { $0.orderOut(nil) }
            windows = []
        }
    }

    @MainActor private static func makeWindow(on screen: NSScreen) -> NSWindow {
        // A non-activating panel may join another app's full-screen Space.
        let window = NSPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.setFrame(screen.frame, display: false)
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.sharingType = .none
        window.hidesOnDeactivate = false
        window.canHide = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.setAccessibilityElement(false)
        return window
    }
}

/// Runs OpenCaffeineBrightnessGuard with a pipe as its standard input. If this process
/// dies in any way, macOS closes the pipe and the guard restores the brightness.
final class BrightnessGuardProcess: BrightnessGuarding {
    private static let log = Logger(subsystem: "com.opencaffeine", category: "dimming")
    private let journal: URL
    private var process: Process?
    private var lifeline: FileHandle?

    init(journal: URL) {
        self.journal = journal
    }

    func start(owner: String) -> Bool {
        if let process, process.isRunning { return true }
        guard let tool = Bundle.main.url(forAuxiliaryExecutable: "OpenCaffeineBrightnessGuard") else { return false }
        let pipe = Pipe()
        let writing = pipe.fileHandleForWriting
        // No other child may hold the pipe open, and a dead guard must not take the app along.
        _ = fcntl(writing.fileDescriptor, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writing.fileDescriptor, F_SETNOSIGPIPE, 1)
        let process = Process()
        process.executableURL = tool
        process.arguments = [journal.path, owner]
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            Self.log.error("Could not start the guard: \(String(describing: error), privacy: .public)")
            return false
        }
        self.process = process
        lifeline = writing
        return true
    }

    func dismiss() {
        try? lifeline?.write(contentsOf: Data([1]))
        try? lifeline?.close()
        lifeline = nil
        process = nil
    }
}

/// A timer that also fires while a menu is open, with some slack to save energy.
func scheduleOnMainRunLoop(after delay: TimeInterval, _ work: @escaping () -> Void) {
    let timer = Timer(timeInterval: delay, repeats: false) { _ in work() }
    timer.tolerance = min(delay / 10, 1)
    RunLoop.main.add(timer, forMode: .common)
}
