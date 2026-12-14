import CoreGraphics
import ImageIO
@testable import OpenCaffeine
import UniformTypeIdentifiers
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
        let image = try imageData(.png)
        let shot = try XCTUnwrap(PendingScreenshot.load(from: file("shot.PNG", image)))
        XCTAssertEqual(shot.fileName, "shot.PNG")
        XCTAssertEqual(shot.mimeType, "image/png")
        XCTAssertEqual(shot.data, image)
        XCTAssertEqual(shot.thumbnail?.width, 64)
        XCTAssertEqual(shot, shot)
    }

    func testAcceptsEveryOfferedFormat() throws {
        for type in [UTType.png, .jpeg, .gif, .heic, .tiff] {
            let url = try file("shot.\(type.preferredFilenameExtension ?? "")", try imageData(type))
            XCTAssertNotNil(PendingScreenshot.load(from: url), type.identifier)
        }
    }

    func testAcceptsAFileOfExactlyTheMaximumSize() throws {
        let url = try file("max.png", try imageData(.png), paddedTo: PendingScreenshot.maxFileSize)
        XCTAssertNotNil(PendingScreenshot.load(from: url))
    }

    func testRejectsTooLargeUnsupportedAndMissingFiles() throws {
        let image = try imageData(.png)
        let tooLarge = try file("big.png", image, paddedTo: PendingScreenshot.maxFileSize + 1)
        XCTAssertNil(PendingScreenshot.load(from: tooLarge))
        XCTAssertNil(PendingScreenshot.load(from: try file("notes.txt", image)))
        XCTAssertNil(PendingScreenshot.load(from: folder.appendingPathComponent("missing.png")))
    }

    func testRejectsFilesThatAreNotWorkingImages() throws {
        XCTAssertNil(PendingScreenshot.load(from: try file("empty.png", Data())))
        XCTAssertNil(PendingScreenshot.load(from: try file("text.png", Data("not an image".utf8))))
        // The signature and size are there, but no pixels.
        let headerOnly = try imageData(.png).prefix(33)
        XCTAssertNil(PendingScreenshot.load(from: try file("header.png", headerOnly)))
    }

    private func imageData(_ type: UTType) throws -> Data {
        let side = 64
        let context = try XCTUnwrap(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side / 2))
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination), type.identifier)
        return data as Data
    }

    private func file(_ name: String, _ data: Data, paddedTo size: Int? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        if let size {
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(size))
            try handle.close()
        }
        return url
    }
}
