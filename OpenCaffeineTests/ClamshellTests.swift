@testable import OpenCaffeine
import XCTest

final class ClamshellTests: XCTestCase {
    private func lid(closed: Bool = true, causesSleep: Bool = true, external: Bool, power: Bool) -> Clamshell {
        Clamshell(closed: closed, causesSleep: causesSleep, externalDisplayConnected: external, onACPower: power)
    }

    /// The reported bug: the kernel's flag said "causes sleep" with two external
    /// displays on AC power, and the Mac was put to sleep under the user.
    func testClosedDisplayModeStaysAwakeWhateverTheKernelFlagSays() {
        XCTAssertFalse(lid(external: true, power: true).shouldSleep)
    }

    func testAShutLidSleepsWithoutBothADisplayAndPower() {
        XCTAssertTrue(lid(external: false, power: true).shouldSleep)
        XCTAssertTrue(lid(external: true, power: false).shouldSleep)
        XCTAssertTrue(lid(external: false, power: false).shouldSleep)
    }

    func testTheKernelFlagStillKeepsAShutMacAwake() {
        XCTAssertFalse(lid(causesSleep: false, external: false, power: true).shouldSleep)
    }

    func testAnOpenLidNeverSleeps() {
        XCTAssertFalse(lid(closed: false, external: false, power: false).shouldSleep)
        XCTAssertFalse(lid(closed: false, external: true, power: true).inClosedDisplayMode)
    }

    // MARK: External displays

    private let monitor: [String: Any] = ["external": true, "DisplayAttributes": ["ProductAttributes": ["ID": 1]]]
    private let unusedPort: [String: Any] = ["external": true]
    private let builtIn: [String: Any] = ["DisplayAttributes": ["ProductAttributes": ["ID": 2]]]

    func testFindsAMonitorAmongUnusedOutputs() {
        XCTAssertTrue(Clamshell.hasExternalDisplay(framebuffers: [builtIn, unusedPort, monitor]))
    }

    /// Apple silicon lists every external output, in use or not.
    func testOutputsWithoutAMonitorDoNotCount() {
        XCTAssertFalse(Clamshell.hasExternalDisplay(framebuffers: [builtIn, unusedPort]))
        let emptied: [String: Any] = ["external": true, "DisplayAttributes": [String: Any]()]
        XCTAssertFalse(Clamshell.hasExternalDisplay(framebuffers: [emptied]))
    }

    /// In case `DisplayAttributes` goes away while the displays sleep.
    func testEitherSignOfAMonitorIsEnough() {
        let uuidOnly: [String: Any] = ["external": true, "IOMFBUUID": "1E6D115B-0000-0000-0C1C-0104B53C2278"]
        XCTAssertTrue(Clamshell.hasExternalDisplay(framebuffers: [uuidOnly]))
        XCTAssertFalse(Clamshell.hasExternalDisplay(framebuffers: [["external": true, "IOMFBUUID": ""]]))
        XCTAssertFalse(Clamshell.hasExternalDisplay(framebuffers: [["IOMFBUUID": "built-in"]]))
    }

    /// Intel Macs have no such services.
    func testNoFramebuffersMeansNoExternalDisplay() {
        XCTAssertFalse(Clamshell.hasExternalDisplay(framebuffers: []))
    }
}
