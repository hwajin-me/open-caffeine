import Foundation
import os.log

// OpenCaffeineHelper runs as root, started by launchd on Open Caffeine's behalf
// (SMAppService.daemon). It can only run `pmset -a disablesleep 1|0` for the signed
// Open Caffeine app, and `pmset sleepnow` when sleep comes back with the lid shut. If a
// user asked for it, it also blocks sleep by itself while nobody is logged in.
// The rules live in `SleepHelperCore`, `LoggedOutKeeper` and `PMSetSleepControl` (Shared, unit-tested);
// this file wires them to the real system and to XPC.

private let log = Logger(subsystem: "com.opencaffeine.helper", category: "helper")

/// Runs `/usr/bin/pmset` with fixed arguments and gives up after 3 s. Returns its
/// standard output, or `nil` if it couldn't run, timed out, or exited non-zero.
private func pmset(_ arguments: [String]) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    do {
        try process.run()
    } catch {
        log.error("Could not run pmset: \(String(describing: error), privacy: .public)")
        return nil
    }
    let command = arguments.joined(separator: " ")
    guard finished.wait(timeout: .now() + 3) == .success else {
        process.terminate()
        log.error("pmset \(command, privacy: .public) timed out")
        return nil
    }
    guard process.terminationStatus == 0 else {
        log.error("pmset \(command, privacy: .public) exited \(process.terminationStatus)")
        return nil
    }
    return String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
}

/// One per app connection; hands requests to the core on the main queue.
private final class AppConnection: NSObject, LidSleepHelperProtocol {
    private let id: Int
    private let user: uid_t
    private let core: SleepHelperCore
    private let keeper: LoggedOutKeeper
    private let relock: ScreenShareRelock

    init(id: Int, user: uid_t, core: SleepHelperCore, keeper: LoggedOutKeeper, relock: ScreenShareRelock) {
        self.id = id
        self.user = user
        self.core = core
        self.keeper = keeper
        self.relock = relock
    }

    func setSleepDisabled(_ disabled: Bool, withReply reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { reply(self.core.request(disabled, by: self.id)) }
    }

    func expectRelaunch() {
        DispatchQueue.main.async { self.core.expectRelaunch(of: self.id) }
    }

    func setStaysAwakeLoggedOut(_ enabled: Bool, withReply reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { reply(!self.core.appIsGone && self.keeper.set(enabled, for: self.user)) }
    }

    func forgetLoggedOutUsers(withReply reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            let relockForgotten = self.relock.forgetEveryone()
            reply(self.keeper.forgetEveryone() && relockForgotten)
        }
    }

    func setNoRelockAfterScreenSharing(_ enabled: Bool, withReply reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { reply(!self.core.appIsGone && self.relock.set(enabled, for: self.user)) }
    }
}

private final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let core: SleepHelperCore
    private let keeper: LoggedOutKeeper
    private let relock: ScreenShareRelock
    private let lock = NSLock()
    private var lastID = 0

    init(core: SleepHelperCore, keeper: LoggedOutKeeper, relock: ScreenShareRelock) {
        self.core = core
        self.keeper = keeper
        self.relock = relock
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement = LidSleepHelper.requirement(forPeer: LidSleepHelper.appIdentifier) else {
            log.error("Helper is not signed with a team identity; refusing connections")
            return false
        }
        let id = lock.withLock {
            lastID += 1
            return lastID
        }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: LidSleepHelperProtocol.self)
        connection.exportedObject = AppConnection(
            id: id, user: connection.effectiveUserIdentifier, core: core, keeper: keeper, relock: relock
        )
        connection.invalidationHandler = { [core] in
            DispatchQueue.main.async { core.connectionClosed(id) }
        }
        DispatchQueue.main.async { [core] in core.connectionOpened() }
        connection.resume()
        return true
    }
}

private let control = PMSetSleepControl(
    marker: LidSleepHelper.marker,
    maxWait: 2,
    run: { pmset($0) != nil },
    readSleepDisabled: { RootDomain.sleepDisabled },
    readSavedSleepDisabled: { PMSetSleepControl.savedSleepDisabled(fromPMSetOutput: pmset(["-g"])) },
    lidShouldSleep: { Clamshell.current()?.shouldSleep ?? false },
    now: { ProcessInfo.processInfo.systemUptime },
    pause: { Thread.sleep(forTimeInterval: $0) }
)
private let core = SleepHelperCore(control: control, retryInterval: 5, lidGrace: 5) { delay, work in
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
}
private let keeper = LoggedOutKeeper(
    core: core,
    store: LoggedOutUsers(url: LidSleepHelper.loggedOutUsers),
    userExists: { getpwuid($0) != nil },
    someoneIsLoggedIn: { LoginSessions.someoneIsLoggedIn },
    pauseReason: {
        SleepBlockSafety.pauseReason(
            power: SystemBatteryProvider().currentPowerStatus(), thermal: ProcessInfo.processInfo.thermalState
        )
    },
    now: { ProcessInfo.processInfo.systemUptime }
)
private let relock = ScreenShareRelock(
    store: LoggedOutUsers(url: LidSleepHelper.noRelockUsers),
    ownedMarker: LidSleepHelper.noRelockOwned,
    preference: RemoteManagementRelockPreference(),
    userExists: { getpwuid($0) != nil }
)
core.staysResident = { keeper.isOn || relock.isOwned }
core.onHolderLost = { keeper.holderLost() }
core.onIdle = {
    log.notice("Nothing left to do; exiting")
    exit(0)  // launchd starts the helper again on the next connection
}

// launchd sends SIGTERM when the helper is unregistered or the Mac shuts down, and
// SIGKILL once ExitTimeOut (30 s in the plist) runs out: put sleep back within that
// window, and exit non-zero if it couldn't be done (KeepAlive then restarts the
// helper if it is still loaded; the marker covers the rest). Even with pmset hanging,
// one attempt ends within about 8 s (3 s for pmset, up to 2 s of read-back, and 3 s
// more for a read already under way), so three attempts 1 s apart fit in 30 s.
signal(SIGTERM, SIG_IGN)
private let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler {
    core.terminate(attempts: 3, retryInterval: 1) { restored in
        log.notice("Terminating; sleep \(restored ? "restored" : "could not be restored", privacy: .public)")
        exit(restored ? 0 : 1)
    }
}
termination.resume()

core.recover()
keeper.evaluate()
relock.apply()  // a user deleted since, or the preference changed meanwhile
private let loginObserver = LoginSessions.observe { keeper.evaluate() }

private let delegate = ListenerDelegate(core: core, keeper: keeper, relock: relock)
private let listener = NSXPCListener(machServiceName: LidSleepHelper.label)
listener.delegate = delegate
listener.resume()
// If the app is deleted while this runs, put sleep back and leave. The path has to be
// read now: later it would follow the app into the Trash. (With the app gone while the
// helper isn't running, sleep is back already; it only exits once that is confirmed.)
private var ownPath = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
proc_pidpath(getpid(), &ownPath, UInt32(ownPath.count))
private var bundleWatch = AppBundleWatch(executable: URL(fileURLWithPath: String(cString: ownPath)))
private let bundleTimer = DispatchSource.makeTimerSource(queue: .main)
bundleTimer.schedule(deadline: .now() + 15, repeating: 15, leeway: .seconds(5))
bundleTimer.setEventHandler {
    keeper.evaluate()  // the battery, the heat, and the moment after a login
    if bundleWatch?.isReplaced == true { core.wasReplacedOnDisk() }
    guard let bundle = bundleWatch?.bundle.path,
          bundleWatch?.isGone(exists: FileManager.default.fileExists(atPath: bundle)) == true else { return }
    log.notice("Open Caffeine was deleted; putting sleep back and leaving")
    bundleTimer.cancel()
    core.appWasDeleted {
        let forgotten = keeper.forgetEveryone()
        return relock.forgetEveryone() && forgotten
    }
}
bundleTimer.resume()
// Started at boot (RunAtLoad) to run the recovery above and to stay awake while nobody is
// logged in. Without the latter, leave if nobody connects.
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { core.idleCheck() }
dispatchMain()
