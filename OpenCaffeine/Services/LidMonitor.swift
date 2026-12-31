import CoreGraphics
import Foundation
import IOKit
import IOKit.pwr_mgt

/// A MacBook's lid: whether there is one, and a callback when it moves. Thin
/// shell over IOKit/CoreGraphics (excluded from the coverage gate); what to do
/// about a shut lid is decided by `ShutLidDisplay`.
final class LidMonitor {
    /// `iokit_family_msg(sub_iokit_powermanagement, 0x100)`; the C macro doesn't import.
    private static let clamshellStateChange: UInt32 = 0xE003_4100

    /// Desktops have no clamshell, so the root domain has no `AppleClamshellState`.
    static var hasLid: Bool { Clamshell.current() != nil }

    static func externalDisplayInUse() -> Bool {
        ExternalDisplays.inUse(online: onlineDisplays(), monitorAttached: Clamshell.monitorAttached())
    }

    static func isAnyDisplayLit() -> Bool {
        onlineDisplays().contains { !$0.isAsleep }
    }

    private typealias DisplayInfo = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
    /// Private, but long-standing. If it is ever gone, AirPlay screens don't count.
    private static let displayInfo: DisplayInfo? = dlopen(
        "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY
    ).flatMap { dlsym($0, "CoreDisplay_DisplayCreateInfoDictionary") }.map { unsafeBitCast($0, to: DisplayInfo.self) }

    private static func onlineDisplays() -> [OnlineDisplay] {
        onlineIDs().map { display in
            let info = displayInfo?(display)?.takeRetainedValue() as? [String: Any]
            return OnlineDisplay(
                isBuiltIn: CGDisplayIsBuiltin(display) != 0,
                isAirPlay: info?["kCGDisplayIsAirPlay"] as? Bool ?? false,
                isAsleep: CGDisplayIsAsleep(display) != 0
            )
        }
    }

    private let onMove: (_ closed: Bool) -> Void
    private var lid = LidTransition(closed: false)
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0

    init(onMove: @escaping (_ closed: Bool) -> Void) {
        self.onMove = onMove
    }

    deinit { stop() }

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        lid = LidTransition(closed: Clamshell.current()?.closed ?? false)
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = Self.withRootDomain { root in
            IOServiceAddInterestNotification(port, root, kIOGeneralInterest, lidInterestCallback, context, &notifier)
        }
        guard result == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            return
        }
        self.port = port
    }

    func stop() {
        if notifier != 0 {
            IOObjectRelease(notifier)
            notifier = 0
        }
        if let port {
            IONotificationPortDestroy(port)
            self.port = nil
        }
    }

    fileprivate func handle(message: UInt32, argument: UnsafeMutableRawPointer?) {
        guard message == Self.clamshellStateChange else { return }
        let closed = Int(bitPattern: argument) & Int(kClamshellStateBit) != 0
        if lid.moved(toClosed: closed) { onMove(closed) }
    }

    private static func withRootDomain<T>(_ body: (io_service_t) -> T) -> T? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return body(root)
    }
}

/// Capture-free trampoline so it converts to a C function pointer for IOKit.
private func lidInterestCallback(
    _ context: UnsafeMutableRawPointer?,
    _ service: io_service_t,
    _ message: UInt32,
    _ argument: UnsafeMutableRawPointer?
) {
    guard let context else { return }
    Unmanaged<LidMonitor>.fromOpaque(context).takeUnretainedValue().handle(message: message, argument: argument)
}

extension LidMonitor {
    // The public display sleep operation would also blank the external monitors.
    private typealias SetEnabled = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Int32) -> Int32
    private static let setEnabled: SetEnabled? = dlopen(
        "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY
    ).flatMap { dlsym($0, "CGSConfigureDisplayEnabled") }.map { unsafeBitCast($0, to: SetEnabled.self) }

    static func panelController() -> ClosedLidPanel {
        ClosedLidPanel(hasMonitor: hasMonitor, candidate: removablePanel, configure: configurePanel)
    }

    private static func onlineIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func hasMonitor() -> Bool {
        onlineIDs().contains { isMonitor($0, requireAwake: false) }
    }

    private static func removablePanel() -> CGDirectDisplayID? {
        let online = onlineIDs()
        guard online.contains(where: { isMonitor($0, requireAwake: true) }) else { return nil }
        return online.first { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsAsleep($0) == 0 }
    }

    private static func isMonitor(_ id: CGDirectDisplayID, requireAwake: Bool) -> Bool {
        guard CGDisplayIsBuiltin(id) == 0,
              let info = displayInfo?(id)?.takeRetainedValue() as? [String: Any] else { return false }
        if requireAwake && CGDisplayIsActive(id) == 0 && CGDisplayIsInMirrorSet(id) == 0 { return false }
        return ExternalDisplays.canReplacePanel(
            asleep: requireAwake && CGDisplayIsAsleep(id) != 0,
            virtual: info["kCGDisplayIsVirtualDevice"] as? Bool,
            airPlay: info["kCGDisplayIsAirPlay"] as? Bool,
            location: info["IODisplayLocation"] as? String
        )
    }

    private static func configurePanel(_ id: CGDirectDisplayID, enabled: Bool) -> Bool {
        guard let setEnabled else { return false }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        guard enabled || (Clamshell.isShut && removablePanel() == id),
              setEnabled(config, id, enabled ? 1 : 0) == 0 else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        // App lifetime only, so WindowServer can undo the change even after a crash.
        return CGCompleteDisplayConfiguration(config, []) == .success
    }
}
