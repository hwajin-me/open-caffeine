@testable import OpenCaffeine
import XCTest

final class BundleTrashWatchTests: XCTestCase {
    func testPlaces() {
        XCTAssertEqual(BundlePlace(path: "/Applications/Open Caffeine.app"), .inPlace)
        XCTAssertEqual(BundlePlace(path: "/Users/me/.Trash/Open Caffeine.app"), .inTrash)
        XCTAssertEqual(BundlePlace(path: "/Volumes/Disk/.Trashes/501/Open Caffeine.app"), .inTrash)
        XCTAssertEqual(BundlePlace(path: "/Users/me/Trash stuff/Open Caffeine.app"), .inPlace)
        XCTAssertEqual(BundlePlace(path: nil), .gone)
    }

    func testTellsOnceUntilPutBack() {
        var path: String? = "/Applications/Open Caffeine.app"
        var told: [BundlePlace] = []
        var pending: [() -> Void] = []
        let watch = BundleTrashWatch(
            locate: { path },
            schedule: { delay, work in
                XCTAssertEqual(delay, BundleTrashWatch.interval)
                pending.append(work)
            },
            onTrashed: { told.append($0) }
        )
        watch.start()
        watch.start()  // once is enough
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(told, [])

        path = "/Users/me/.Trash/Open Caffeine.app"
        pending.removeFirst()()
        watch.check()
        XCTAssertEqual(told, [.inTrash])

        path = nil
        watch.check()
        XCTAssertEqual(told, [.inTrash])  // still the same time

        path = "/Applications/Open Caffeine.app"
        watch.check()
        path = nil
        watch.check()
        XCTAssertEqual(told, [.inTrash, .gone])
    }

    func testWaitsUntilItCanAsk() {
        var canAsk = false
        var told: [BundlePlace] = []
        let watch = BundleTrashWatch(
            locate: { nil }, schedule: { _, _ in }, canAsk: { canAsk }, onTrashed: { told.append($0) }
        )
        watch.check()
        XCTAssertEqual(told, [])
        canAsk = true
        watch.check()
        XCTAssertEqual(told, [.gone])
    }

    func testAnEjectedDiskIsNotADeletion() {
        var folderExists = false
        var path: String?
        var told: [BundlePlace] = []
        let watch = BundleTrashWatch(
            locate: { path }, schedule: { _, _ in }, launchFolderExists: { folderExists },
            onTrashed: { told.append($0) }
        )
        watch.check()
        XCTAssertEqual(told, [])
        path = "/Users/me/.Trash/Open Caffeine.app"  // the Trash is always the Trash
        watch.check()
        XCTAssertEqual(told, [.inTrash])
        path = "/Applications/Open Caffeine.app"
        watch.check()
        path = nil
        folderExists = true
        watch.check()
        XCTAssertEqual(told, [.inTrash, .gone])
    }

    func testStopsWithItsOwner() {
        var pending: [() -> Void] = []
        var watch: BundleTrashWatch? = BundleTrashWatch(
            locate: { nil }, schedule: { pending.append($1) }, onTrashed: { _ in }
        )
        watch?.start()
        watch = nil
        pending.removeFirst()()
        XCTAssertTrue(pending.isEmpty)
    }
}
