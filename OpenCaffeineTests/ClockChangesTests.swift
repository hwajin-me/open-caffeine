import AppKit
@testable import OpenCaffeine
import XCTest

final class ClockChangesTests: XCTestCase {
    func testReportsWakeAndClockChangesOnTheMainThread() {
        let workspace = NotificationCenter()
        let center = NotificationCenter()
        let reported = expectation(description: "both changes")
        reported.expectedFulfillmentCount = 2
        let subscription = ClockChanges.publisher(workspace: workspace, center: center).sink {
            XCTAssertTrue(Thread.isMainThread)
            reported.fulfill()
        }
        defer { subscription.cancel() }
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        DispatchQueue.global().async { center.post(name: .NSSystemClockDidChange, object: nil) }
        wait(for: [reported], timeout: 2)
    }
}
