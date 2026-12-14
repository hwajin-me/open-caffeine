import Foundation
@testable import OpenCaffeine

final class MockDisplaySleeper: DisplaySleeping {
    private(set) var sleepCount = 0
    var error: Error?
    var onSleep: (() -> Void)?

    private(set) var wakeCount = 0

    func wakeDisplays() { wakeCount += 1 }

    func sleepDisplayNow() throws {
        sleepCount += 1
        onSleep?()
        if let error { throw error }
    }
}
