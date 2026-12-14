import AppKit
import os.log
import ServiceManagement

// Live, OS-touching implementations behind `DisplayDimmer` and `BrightnessDimmer`:
// thin shells, excluded from the coverage gate. Hardware brightness is in
// Shared/Brightness/DisplayServicesBrightness.swift, where the agent can use it too.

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

/// The brightness guard's registration with launchd. Being per user it needs no approval,
/// but the user can turn it off in System Settings › General › Login Items.
struct BrightnessAgentRegistration: AgentRegistering {
    private static let log = Logger(subsystem: "com.opencaffeine", category: "dimming")
    private let service = SMAppService.agent(plistName: BrightnessAgent.plistName)

    var status: BrightnessAgentStatus {
        switch service.status {
        case .enabled: .enabled
        case .requiresApproval: .disabledByUser
        default: .notRegistered
        }
    }

    func register() throws { try service.register() }

    func unregister(_ completion: @escaping () -> Void) {
        service.unregister { error in
            if let error { Self.log.error("Unregistering: \(String(describing: error), privacy: .public)") }
            DispatchQueue.main.async(execute: completion)
        }
    }

    func unregisterNow() throws {
        if status != .notRegistered { try service.unregister() }
    }

    /// `nil` for builds without a team: they can't tell the agent from an impostor.
    static func connect() -> NSXPCConnection? {
        guard let requirement = PeerTrust.requirement(forPeer: BrightnessAgent.label) else { return nil }
        let connection = NSXPCConnection(machServiceName: BrightnessAgent.label)
        connection.setCodeSigningRequirement(requirement)
        return connection
    }
}

/// A timer that also fires while a menu is open, with some slack to save energy.
func scheduleOnMainRunLoop(after delay: TimeInterval, _ work: @escaping () -> Void) {
    let timer = Timer(timeInterval: delay, repeats: false) { _ in work() }
    timer.tolerance = min(delay / 10, 1)
    RunLoop.main.add(timer, forMode: .common)
}
