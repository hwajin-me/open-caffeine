import AppKit
import Carbon.HIToolbox
import Combine
import IOKit.pwr_mgt
import KeyboardShortcuts
import os.log
import ServiceManagement
import UserNotifications

// Live, OS-touching implementations of the service seams. Everything here is a
// thin pass-through to a system API with no branching logic of its own, so it is
// excluded from the coverage gate (see Scripts/coverage-gate.sh). The testable
// logic lives in the corresponding `*Providing` / `*Controlling` types.

// MARK: - Files and the current boot

/// The files the app writes itself. `RemovalFiles` deletes the folder.
enum AppFiles {
    private static let folder = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "com.opencaffeine.OpenCaffeine")
    static let brightnessJournal = folder.appending(path: BrightnessJournalFile.name)
    static let sessionToResume = folder.appending(path: "resume-session.json")
}

extension SessionResumeStore {
    static func live() -> SessionResumeStore {
        var id = [CChar](repeating: 0, count: 64)
        var size = id.count
        sysctlbyname("kern.bootsessionuuid", &id, &size, nil, 0)
        return SessionResumeStore(
            url: AppFiles.sessionToResume, boot: String(cString: id), clock: CaffeineSession.realTime
        )
    }
}

// MARK: - Sleep assertion (IOKit power management)

struct IOKitPowerAssertionAPI: PowerAssertionAPI {
    func create(type: String, reason: String, id: inout IOPMAssertionID) -> IOReturn {
        IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
    }

    func release(id: IOPMAssertionID) -> IOReturn {
        IOPMAssertionRelease(id)
    }
}

// MARK: - Display sleep (pmset)

/// `pmset displaysleepnow`: every display sleeps right away and the Mac keeps
/// running. Needs no admin rights. A failure only shows up as the exit status,
/// which arrives after `run()` returns, so it is logged rather than thrown.
struct PMSetDisplaySleeper: DisplaySleeping {
    /// Whether this login session owns the console. Unknown counts as not: the one
    /// thing it gates (`keptUnlocked`, the notification wake guard) fails safe that way.
    static func sessionIsOnConsole() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session[kCGSessionOnConsoleKey as String] as? Bool ?? false
    }

    /// After a crash the new assertion cannot light a sleeping display by itself.
    @MainActor
    static func handleLaunch(started: Bool, keepsDisplayAwake: Bool, guardWake: NotificationWakeGuard) {
        guard anyDisplayAsleep() else { return }
        if AppLaunchLogic.wakesDisplays(
            started: started, keepsDisplayAwake: keepsDisplayAwake, displaysAsleep: true,
            nobodySees: Clamshell.current()?.closed == true && !LidMonitor.externalDisplayInUse(),
            idleSeconds: IdleTime.current().hardware
        ) {
            PMSetDisplaySleeper().wakeDisplays()
        } else {
            guardWake.displaysDidSleep()
        }
    }

    private static let log = Logger(subsystem: "com.opencaffeine", category: "display")

    func wakeDisplays() {
        var assertion = IOPMAssertionID(0)
        let result = IOPMAssertionDeclareUserActivity(
            "Open Caffeine: waking the displays" as CFString, kIOPMUserActiveLocal, &assertion
        )
        if result != kIOReturnSuccess { Self.log.error("Waking the displays failed: \(result, format: .decimal)") }
    }

    /// Whether any online display is asleep.
    static func anyDisplayAsleep() -> Bool {
        onlineDisplays().contains { CGDisplayIsAsleep($0) != 0 }
    }

    /// The displays that are connected, asleep or not.
    static func onlineDisplays() -> Set<CGDirectDisplayID> {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Set(ids.prefix(Int(count)))
    }

    func sleepDisplayNow() throws {
        let pmset = Process()
        pmset.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        pmset.arguments = ["displaysleepnow"]
        pmset.terminationHandler = { process in
            guard process.terminationStatus != 0 else { return }
            Self.log.error("pmset displaysleepnow exited with status \(process.terminationStatus)")
        }
        try pmset.run()
    }
}

/// Lights the displays, and says so: the user wants to see them.
struct WakeReportingDisplay: DisplaySleeping {
    let onWake: () -> Void
    private let display = PMSetDisplaySleeper()

    func sleepDisplayNow() throws { try display.sleepDisplayNow() }

    func wakeDisplays() {
        onWake()
        display.wakeDisplays()
    }
}

/// `pmset sleepnow`, like choosing Sleep from the Apple menu. The console user may
/// run it without admin rights; a failure shows up only in the exit status.
struct PMSetSystemSleeper: SystemSleeping {
    private static let log = Logger(subsystem: "com.opencaffeine", category: "lid")

    func sleepNow() throws {
        let pmset = Process()
        pmset.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        pmset.arguments = ["sleepnow"]
        pmset.terminationHandler = { process in
            guard process.terminationStatus != 0 else { return }
            Self.log.error("pmset sleepnow exited with status \(process.terminationStatus)")
        }
        try pmset.run()
    }
}

// MARK: - Telling the user (NSAlert, Notification Center)

/// Shown on the next run-loop turn, so the caller isn't held up by the modal alert.
/// Not through the main dispatch queue, which would stand still until it is closed.
struct ModalAlerter: UserAlerting {
    func showAlert(title: String, message: String) {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = title
                alert.informativeText = message
                alert.addButton(withTitle: "OK")
                FrontPresenter.runModal(alert)
            }
        }
    }
}

final class SystemNotifier: NSObject, UserNotifying, UNUserNotificationCenterDelegate {
    private static let log = Logger(subsystem: "com.opencaffeine", category: "notifications")
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func permission(_ completion: @escaping (NotificationPermission) -> Void) {
        center.getNotificationSettings { settings in
            let permission: NotificationPermission = switch settings.authorizationStatus {
            case .notDetermined: .notAsked
            case .denied: .denied
            default: .allowed
            }
            DispatchQueue.main.async { completion(permission) }
        }
    }

    func requestPermission(_ completion: @escaping (Bool) -> Void) {
        center.requestAuthorization(options: [.alert]) { allowed, error in
            if let error {
                Self.log.error("Permission request: \(String(describing: error), privacy: .public)")
            }
            DispatchQueue.main.async { completion(allowed) }
        }
    }

    func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        // One identifier: a newer message replaces the older one.
        center.add(UNNotificationRequest(identifier: "lowBattery", content: content, trigger: nil)) { error in
            guard let error else { return }
            Self.log.error("Notification not shown: \(String(describing: error), privacy: .public)")
        }
    }

    /// Without this, macOS hides the app's notifications while one of its windows is in front.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}

// MARK: - Login item (ServiceManagement)

extension SMAppService: LoginItemControlling {
    var state: LoginItemState {
        switch status {
        case .enabled: .enabled
        case .requiresApproval: .waitingForApproval
        default: .notRegistered
        }
    }
}

// MARK: - Global hot key (KeyboardShortcuts)

extension KeyboardShortcuts.Name {
    static let toggleCaffeine = Self("toggleCaffeine")
}

func registerToggleHotKey(_ handler: @escaping () -> Void) {
    KeyboardShortcuts.onKeyDown(for: .toggleCaffeine, action: handler)
}

/// The toggle hot key, as KeyboardShortcuts keeps it: JSON text in `UserDefaults.standard`.
/// `setShortcut` is what the recorder in Settings calls. It saves the hot key, registers
/// it with the system in place of the old one, and updates a recorder on screen.
struct ToggleHotKeyStore: HotKeyStoring {
    var changes: AnyPublisher<Void, Never> {
        NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification, object: UserDefaults.standard)
            .receive(on: RunLoop.main)
            .map { _ in hotKey() }
            .prepend(hotKey())
            .removeDuplicates()
            .dropFirst()
            .map { _ in }
            .eraseToAnyPublisher()
    }

    func hotKey() -> SyncedHotKey? {
        KeyboardShortcuts.getShortcut(for: .toggleCaffeine).flatMap {
            SyncedHotKey(keyCode: $0.carbonKeyCode, carbonModifiers: $0.carbonModifiers)
        }
    }

    func setHotKey(_ hotKey: SyncedHotKey?) -> Bool {
        if let hotKey, !Self.isUsable(hotKey) { return false }
        KeyboardShortcuts.setShortcut(
            hotKey.map { .init(carbonKeyCode: $0.keyCode, carbonModifiers: $0.carbonModifiers) },
            for: .toggleCaffeine
        )
        return true
    }

    /// `setShortcut` drops the old hot key first and only prints a failure, so try the new
    /// one beforehand. A hot key that another app also uses can't be detected: macOS lets
    /// both register it.
    static func isUsable(_ hotKey: SyncedHotKey) -> Bool {
        var systemHotKeys: Unmanaged<CFArray>?
        if CopySymbolicHotKeys(&systemHotKeys) == noErr,
           let list = systemHotKeys?.takeRetainedValue() as? [[String: Any]],
           hotKey.isTaken(by: list) { return false }
        var registration: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(hotKey.keyCode), UInt32(hotKey.carbonModifiers),
            EventHotKeyID(signature: 0x4F435379, id: 1),  // "OCSy"
            GetEventDispatcherTarget(), 0, &registration
        )
        guard status == noErr, let registration else { return false }
        return UnregisterEventHotKey(registration) == noErr
    }
}
