import AppKit
@testable import OpenCaffeine
import XCTest

final class MenuBarGlyphArtworkTests: XCTestCase {
    /// Styles that are hollow outlines until the Mac is kept awake.
    private let hollowStyles: [MenuBarIconStyle] = [.macBook, .outlineMug, .outlineToGo, .outlineSaucer, .dot]

    func testWakingUpKeepsEveryShapeInPlace() {
        for style in MenuBarIconStyle.allCases {
            let idle = artwork(style, isAwake: false)
            let awake = artwork(style, isAwake: true)
            XCTAssertTrue(idle.fills.allSatisfy(awake.fills.contains), style.rawValue)
            XCTAssertTrue(idle.strokes.allSatisfy { stroke in
                awake.strokes.contains { $0.path == stroke.path && $0.width == stroke.width }
            }, style.rawValue)
        }
    }

    func testHollowStylesFillTheirOutlineWhenAwake() throws {
        for style in hollowStyles {
            let idle = artwork(style, isAwake: false)
            let added = artwork(style, isAwake: true).fills.filter { !idle.fills.contains($0) }
            let filled = try XCTUnwrap(added.first, style.rawValue)
            XCTAssertEqual(added.count, 1, style.rawValue)
            XCTAssertTrue(idle.strokes.contains { $0.path == filled }, "\(style.rawValue) fills its own outline")
        }
    }

    func testAwakeIsClearlyHeavierAtMenuBarSize() throws {
        for style in MenuBarIconStyle.allCases {
            let idle = try inkCoverage(style, isAwake: false)
            let awake = try inkCoverage(style, isAwake: true)
            XCTAssertGreaterThan(idle, 0, style.rawValue)
            XCTAssertGreaterThan(awake, idle * (hollowStyles.contains(style) ? 1.3 : 1.05), style.rawValue)
        }
    }

    func testImageIsATemplateOfTheSameSizeInBothStates() {
        for style in MenuBarIconStyle.allCases {
            for isAwake in [false, true] {
                let image = MenuBarGlyphRenderer.image(MenuBarIcon(style: style, isAwake: isAwake))
                XCTAssertTrue(image.isTemplate)
                XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
            }
        }
    }

    private func artwork(_ style: MenuBarIconStyle, isAwake: Bool) -> MenuBarGlyphArtwork {
        MenuBarGlyphArtwork(MenuBarIcon(style: style, isAwake: isAwake))
    }

    /// Sum of the opacity of every pixel of the real image at 18 pt on a 1x display.
    private func inkCoverage(_ style: MenuBarIconStyle, isAwake: Bool) throws -> Double {
        let side = Int(MenuBarGlyphArtwork.side)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        MenuBarGlyphRenderer.image(MenuBarIcon(style: style, isAwake: isAwake))
            .draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        var total = 0.0
        for row in 0..<side {
            for column in 0..<side {
                total += Double(bitmap.colorAt(x: column, y: row)?.alphaComponent ?? 0)
            }
        }
        return total
    }
}
