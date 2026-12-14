import Foundation
import os.log

// OpenCaffeineBrightnessGuard runs next to Open Caffeine, as the same user, while it
// has displays darkened. Their brightness outlives the app, so if the app crashes or
// is killed this process gives it back.
//
// Usage: OpenCaffeineBrightnessGuard <journal file> <owner>
//
// Its standard input is a pipe the app holds open. A byte means "all displays are
// back, goodbye"; end of file without one means the app is gone.

// Survive what ends the app: a logout, or Ctrl-C when it was started from Terminal.
for signalNumber in [SIGTERM, SIGINT, SIGHUP] { signal(signalNumber, SIG_IGN) }
_ = setsid()

guard CommandLine.arguments.count == 3 else { exit(EX_USAGE) }

var goodbye: UInt8 = 0
var count = 0
repeat { count = read(STDIN_FILENO, &goodbye, 1) } while count < 0 && errno == EINTR
if count > 0 { exit(0) }

Logger(subsystem: "com.opencaffeine.guard", category: "dimming").notice("App is gone; restoring the brightness")
BrightnessGuard(
    journal: BrightnessJournalFile(url: URL(fileURLWithPath: CommandLine.arguments[1])),
    control: DisplayServicesBrightness(),
    owner: CommandLine.arguments[2],
    wait: { delay in
        // Spinning the run loop keeps the list of displays up to date; it returns at
        // once when nothing is attached to it, hence the sleep.
        let end = Date(timeIntervalSinceNow: delay)
        RunLoop.current.run(until: end)
        Thread.sleep(until: end)
    }
).appDidVanish()
