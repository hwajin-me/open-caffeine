@testable import OpenCaffeine
import XCTest

final class AppBundleReplacedTests: XCTestCase {
    func testNoticesAnotherFileWhereItWasStartedFrom() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        let tools = folder.appending(path: "Open Caffeine.app/Contents/MacOS")
        try files.createDirectory(at: tools, withIntermediateDirectories: true)
        let helper = tools.appending(path: "OpenCaffeineHelper")
        try Data("old".utf8).write(to: helper)
        let watch = try XCTUnwrap(AppBundleWatch(executable: helper))
        XCTAssertFalse(watch.isReplaced)

        let old = folder.appending(path: "old")
        try files.moveItem(at: helper, to: old)  // kept, so its file number isn't reused
        XCTAssertFalse(watch.isReplaced, "missing for a moment")
        try Data("new".utf8).write(to: helper)
        XCTAssertTrue(watch.isReplaced)
    }
}
