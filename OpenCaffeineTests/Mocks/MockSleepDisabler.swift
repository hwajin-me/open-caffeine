import Foundation
@testable import OpenCaffeine
import XCTest

final class MockSleepDisabler: SleepDisabling {
    /// Every value asked for, in order.
    private(set) var requests: [Bool] = []
    /// Whether macOS accepts the change (immediate replies).
    var accepts = true
    /// Holds replies until `reply(_:)`, like a slow XPC round trip.
    var defersReplies = false
    /// Runs after each request is recorded.
    var onRequest: (() -> Void)?
    private var pending: [(Bool) -> Void] = []

    var pendingReplies: Int { pending.count }

    func setSleepDisabled(_ disabled: Bool, completion: @escaping (Bool) -> Void) {
        requests.append(disabled)
        onRequest?()
        if defersReplies {
            pending.append(completion)
        } else {
            completion(accepts)
        }
    }

    /// Every `recover(reregister:)` call, in order.
    private(set) var recoveries: [Bool] = []

    var onRecovery: (() -> Void)?

    func recover(reregister: Bool) {
        recoveries.append(reregister)
        onRecovery?()
    }

    /// Delivers the oldest held reply.
    func reply(_ accepted: Bool) {
        guard !pending.isEmpty else { return XCTFail("nothing was asked") }
        pending.removeFirst()(accepted)
    }
}
