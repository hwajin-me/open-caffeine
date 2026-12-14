@testable import OpenCaffeine
import XCTest

final class PendingScreenshotLoadTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testLoadsASupportedImageFile() throws {
        let shot = try XCTUnwrap(PendingScreenshot.load(from: file("shot.PNG", size: 12)))
        XCTAssertEqual(shot.fileName, "shot.PNG")
        XCTAssertEqual(shot.mimeType, "image/png")
        XCTAssertEqual(shot.data.count, 12)
    }

    func testAcceptsAFileOfExactlyTheMaximumSize() throws {
        XCTAssertNotNil(PendingScreenshot.load(from: try file("max.png", size: PendingScreenshot.maxFileSize)))
    }

    func testRejectsTooLargeUnsupportedAndMissingFiles() throws {
        XCTAssertNil(PendingScreenshot.load(from: try file("big.png", size: PendingScreenshot.maxFileSize + 1)))
        XCTAssertNil(PendingScreenshot.load(from: try file("notes.txt", size: 12)))
        XCTAssertNil(PendingScreenshot.load(from: folder.appendingPathComponent("missing.png")))
    }

    /// A sparse file, so the large ones cost nothing.
    private func file(_ name: String, size: Int) throws -> URL {
        let url = folder.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
        return url
    }
}
