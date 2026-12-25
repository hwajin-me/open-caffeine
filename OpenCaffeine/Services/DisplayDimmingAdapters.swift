import AppKit
import os
import ServiceManagement

// Live, OS-touching implementations behind `DisplayDimmer` and `BrightnessDimmer`:
// thin shells, excluded from the coverage gate. Hardware brightness is in
// Shared/Brightness/DisplayServicesBrightness.swift, where the agent can use it too.

extension IdleTime {
    /// What people do with a mouse, trackpad, tablet or keyboard: buttons, movement,
    /// keys, media keys, scrolling and gestures. Not "any event", which would include
    /// whatever else the system posts.
    static let inputTypes = [1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 14, 22, 23, 24, 25, 26, 27, 29]
        .compactMap(CGEventType.init(rawValue:))

    /// Reads counters macOS keeps anyway: sees no keystrokes, so needs no permission.
    static func current() -> IdleTime {
        func idle(_ state: CGEventSourceStateID) -> TimeInterval {
            // A loop, not map/min: this runs ten times a second while dark.
            var least = TimeInterval.infinity
            for type in inputTypes {
                least = min(least, CGEventSource.secondsSinceLastEventType(state, eventType: type))
            }
            return least.isFinite ? least : 0
        }
        func events(_ state: CGEventSourceStateID) -> UInt64 {
            inputTypes.reduce(0) { $0 + UInt64(CGEventSource.counterForEventType(state, eventType: $1)) }
        }
        // Counted first: input between the reads then shows up in the next count.
        let hardwareEvents = events(.hidSystemState), sessionEvents = events(.combinedSessionState)
        return IdleTime(
            hardware: idle(.hidSystemState), session: idle(.combinedSessionState),
            hardwareEvents: hardwareEvents, sessionEvents: sessionEvents
        )
    }
}

/// Watches input as it leaves the devices, to tell people from automation tools: what
/// a mouse, trackpad or keyboard sends carries no process, what an app posts carries
/// its own. Seeing keys takes the Input Monitoring permission; without it this stays
/// off, since a typist would look idle.
final class DeviceInputMonitor {
    private static let log = Logger(subsystem: "com.opencaffeine", category: "dimming")
    /// How often to look for the permission again while it is missing.
    private static let permissionRecheck: TimeInterval = 5

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// System uptime of the last input from a device.
    private var lastDeviceInput: TimeInterval = 0
    /// Inputs from devices seen so far.
    private var deviceEvents: UInt64 = 0
    private var lastPermissionCheck: TimeInterval = -.infinity
    private var lastHealthCheck: TimeInterval = -.infinity
    private var hasAskedForPermission = false

    /// Asking costs about 6 ms, up to 27 (a round trip to TCC): too much for the main
    /// thread every few seconds. After the first answer it is asked again in the
    /// background and the last answer used, which is at most one check old.
    var hasPermission: Bool {
        let (known, asked) = permission.withLock { ($0.answer, $0.asked) }
        guard let known else {
            let answer = CGPreflightListenEventAccess()
            permission.withLock { if $0.asked == asked { $0.answer = answer } }
            return answer
        }
        Self.permissionQueue.async { [permission] in
            let answer = CGPreflightListenEventAccess()
            // An answer asked for before the last reset is out of date.
            permission.withLock { if $0.asked == asked { $0.answer = answer } }
        }
        return known
    }
    private struct Permission {
        var answer: Bool?
        /// Counts the resets, so a late answer can't overwrite a newer one.
        var asked = 0
    }
    private let permission = OSAllocatedUnfairLock(initialState: Permission())

    /// The next look asks on the spot: the answer may have changed while nobody looked.
    private func forgetPermission() {
        permission.withLock {
            $0.answer = nil
            $0.asked += 1
        }
    }
    private static let permissionQueue = DispatchQueue(label: "com.opencaffeine.input-permission", qos: .utility)

    /// Idle times that count devices only, or `nil` while those can't be seen.
    /// - Parameter counters: Read only when the tap is started.
    func deviceIdleTime(counters: @autoclosure () -> IdleTime) -> IdleTime? {
        if tap == nil { start(counters: counters(), now: false) }
        guard let tap else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        // Check the tap on every sample. A key missed during a five-second gap would
        // look older than the previous sample when we switch back to system counters.
        let checkPermission = now - lastHealthCheck >= Self.permissionRecheck
        guard CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap),
              !checkPermission || hasPermission else {
            Self.log.error("Can't watch input any more; automation counts as use again")
            tapFailed(at: now)
            return nil
        }
        if checkPermission { lastHealthCheck = now }
        return IdleTime.onlyDevices(now - lastDeviceInput, events: deviceEvents)
    }

    /// When switched on: watches from now on, or asks for the permission once per run
    /// (the answer is given in System Settings).
    func begin() {
        lastPermissionCheck = -.infinity
        forgetPermission()
        start(counters: IdleTime.current(), now: true)
        guard tap == nil, !hasPermission, !hasAskedForPermission else { return }
        hasAskedForPermission = true
        CGRequestListenEventAccess()
    }

    func stop() {
        lastPermissionCheck = -.infinity  // a permission granted meanwhile is seen at once
        forgetPermission()
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        Self.log.notice("Stopped telling device input from automation")
    }

    /// Enter the same cooldown for silent failures and explicit disable notifications.
    func tapFailed(at now: TimeInterval) {
        stop()
        lastPermissionCheck = now
    }

    func canStart(at now: TimeInterval) -> Bool {
        tap == nil && now - lastPermissionCheck >= Self.permissionRecheck
    }

    /// - Parameter now: Whether input until now was the user's own, as it is when the
    ///   switch was just used; otherwise the counters are the best guess.
    private func start(counters: @autoclosure () -> IdleTime, now isFresh: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        guard canStart(at: now) else { return }
        lastPermissionCheck = now
        guard hasPermission else { return }
        let mask = IdleTime.inputTypes.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: Self.callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return Self.log.error("Couldn't watch input; automation counts as use")
        }
        // Until the first event: the counters can only be shorter than the truth.
        lastDeviceInput = isFresh ? now : now - counters().hardware
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        Self.log.notice("Telling device input from automation")
    }

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        guard let info else { return Unmanaged.passUnretained(event) }
        let monitor = Unmanaged<DeviceInputMonitor>.fromOpaque(info).takeUnretainedValue()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // A successful re-enable would hide any input missed during the outage.
            // Use the counters until the next permission check, then recreate the tap.
            monitor.tapFailed(at: ProcessInfo.processInfo.systemUptime)
        default:
            if event.getIntegerValueField(.eventSourceUnixProcessID) == 0 {
                monitor.lastDeviceInput = ProcessInfo.processInfo.systemUptime
                monitor.deviceEvents &+= 1
            }
        }
        return Unmanaged.passUnretained(event)
    }

    deinit { stop() }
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
    timer.tolerance = min(delay / 5, 1)
    RunLoop.main.add(timer, forMode: .common)
}

/// Whether Universal Control links this Mac to another Mac or iPad. There is no API for
/// it: its agent holds TCP connections to the other device while linked. Reading the
/// sockets of the user's own process needs no permission.
enum UniversalControlLink {
    static var isLinked: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.universalcontrol")
            .contains { hasConnection($0.processIdentifier) }
    }

    private static func hasConnection(_ pid: pid_t) -> Bool {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let wanted = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard wanted > 0 else { return false }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(wanted) / stride)
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        return files.prefix(Int(max(bytes, 0)) / stride).contains { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return false }
            var socket = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            return proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size
                && socket.psi.soi_kind == Int32(SOCKINFO_TCP)
                && socket.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_ESTABLISHED)
        }
    }
}
