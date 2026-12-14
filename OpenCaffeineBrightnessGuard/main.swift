import AppKit
import os.log

// OpenCaffeineBrightnessGuard is a launchd agent of the logged-in user, registered while
// "Dim displays when idle" is on (SMAppService.agent). It gives darkened displays their
// brightness back when Open Caffeine can't. The rules, and what they can't cover, are in
// `BrightnessAgentCore` (Shared, unit-tested); this file wires them to the real system.

private let log = Logger(subsystem: "com.opencaffeine.guard", category: "dimming")
private var journalURL = URL.applicationSupportDirectory
    .appending(path: BrightnessAgent.appIdentifier).appending(path: BrightnessJournalFile.name)
private var control: BrightnessControlling = DisplayServicesBrightness()
private var isSimulated = false

#if DEBUG
// For trying out this program without launchd or a display: `--simulate <folder>` uses the
// journal in that folder and, as the one display, the number in its file "level".
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--simulate" {
    let folder = URL(filePath: CommandLine.arguments[2])
    journalURL = folder.appending(path: BrightnessJournalFile.name)
    control = SimulatedDisplay(file: folder.appending(path: "level"))
    isSimulated = true
}

struct SimulatedDisplay: BrightnessControlling {
    let file: URL
    func displays() -> [ControllableDisplay] { [ControllableDisplay(id: "simulated", hardware: "1-2-3", number: 0)] }
    func brightness(of display: ControllableDisplay) -> Float? {
        (try? String(contentsOf: file, encoding: .utf8)).flatMap { Float($0.trimmingCharacters(in: .newlines)) }
    }
    func setBrightness(_ level: Float, of display: ControllableDisplay) {
        try? String(level).write(to: file, atomically: true, encoding: .utf8)
    }
}
#endif

private let core = BrightnessAgentCore(
    journal: BrightnessJournalFile(url: journalURL),
    control: control,
    clock: { ProcessInfo.processInfo.systemUptime },
    schedule: { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }
)
core.onIdle = { exit(0) }  // launchd starts the agent again when the app connects

// Anything but 0 makes launchd start the agent again, if it is still registered.
signal(SIGTERM, SIG_IGN)
private let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler { core.terminate { isRestored in exit(isRestored ? 0 : 1) } }
termination.resume()

private let service = BrightnessAgentService(core: core) { connection in
    guard let requirement = PeerTrust.requirement(forPeer: BrightnessAgent.appIdentifier) else {
        log.error("Not signed with a team identity; refusing connections")
        return false
    }
    connection.setCodeSigningRequirement(requirement)
    return true
}
private let listener = NSXPCListener(machServiceName: BrightnessAgent.label)
listener.delegate = service
if !isSimulated { listener.resume() }

// The window server only tells processes with an application object about displays.
NSApplication.shared.setActivationPolicy(.prohibited)
CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
    guard !flags.contains(.beginConfigurationFlag) else { return }
    // Displays that just connected need a moment before their brightness can be trusted.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { core.displaysDidChange() }
}, nil)

core.start()
NSApplication.shared.run()
