@testable import OpenCaffeine
import XCTest

@MainActor
final class FeedbackAttachmentTests: XCTestCase {
    /// Accepts every file whose name doesn't start with "bad" and remembers what was read.
    private final class Loader: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        private var onMainThread = false
        /// If set, reading waits for a signal, so a test can act in the middle of it.
        var gate: DispatchSemaphore?

        var loaded: [String] { lock.withLock { names } }
        var usedMainThread: Bool { lock.withLock { onMainThread } }

        func load(_ url: URL) -> PendingScreenshot? {
            gate?.wait()
            lock.withLock {
                names.append(url.lastPathComponent)
                if Thread.isMainThread { onMainThread = true }
            }
            guard !url.lastPathComponent.hasPrefix("bad") else { return nil }
            return PendingScreenshot(data: Data([1]), fileName: url.lastPathComponent, mimeType: "image/png")
        }
    }

    private let loader = Loader()

    private func makeModel(attached: Int = 0) -> FeedbackViewModel {
        let shots = (0..<attached).map {
            PendingScreenshot(data: Data([1]), fileName: "old\($0).png", mimeType: "image/png")
        }
        return FeedbackViewModel(
            service: MockFeedbackService(),
            draft: FeedbackDraft(rating: 4, screenshots: shots),
            loadScreenshot: { [loader] in loader.load($0) }
        )
    }

    private func urls(_ names: String...) -> [URL] {
        names.map { URL(fileURLWithPath: "/pictures/\($0)") }
    }

    func testReadsOnlyAsManyFilesAsFitAndOffTheMainThread() async {
        let model = makeModel(attached: 1)
        await model.attachScreenshots(from: urls("1", "2", "3", "4"))
        XCTAssertEqual(loader.loaded, ["1", "2"])
        XCTAssertFalse(loader.usedMainThread)
        XCTAssertEqual(model.draft.screenshots.map(\.fileName), ["old0.png", "1", "2"])
        XCTAssertEqual(model.attachmentNotice, "You can attach up to 3 screenshots.")
        XCTAssertFalse(model.isLoadingScreenshots)
        XCTAssertFalse(model.canAddScreenshots)
    }

    func testAnUnusableFileIsReportedAndTakesNoSlot() async {
        let model = makeModel()
        await model.attachScreenshots(from: urls("1", "bad", "2", "3"))
        XCTAssertEqual(model.draft.screenshots.map(\.fileName), ["1", "2", "3"])
        XCTAssertEqual(model.attachmentNotice, "Skipped 1 file. Attach working images under 10 MB.")
    }

    func testReportsSkippedAndOverflowingFilesTogether() async {
        let model = makeModel(attached: 2)
        await model.attachScreenshots(from: urls("bad1", "bad2", "1", "2"))
        XCTAssertEqual(
            model.attachmentNotice,
            "Skipped 2 files. Attach working images under 10 MB. You can attach up to 3 screenshots."
        )
    }

    func testFilesThatFitLeaveNoNotice() async {
        let model = makeModel()
        await model.attachScreenshots(from: urls("1"))
        XCTAssertNil(model.attachmentNotice)
        XCTAssertTrue(model.canAddScreenshots)
    }

    func testPickingNothingChangesNothing() async {
        let model = makeModel()
        model.attachmentNotice = "earlier"
        await model.attachScreenshots(from: [])
        XCTAssertEqual(model.attachmentNotice, "earlier")
    }

    func testChecksTheSlotsAgainAfterLoading() async {
        let model = makeModel(attached: 1)
        let gate = DispatchSemaphore(value: 0)
        loader.gate = gate
        let attaching = Task { await model.attachScreenshots(from: urls("1", "2")) }
        while !model.isLoadingScreenshots { await Task.yield() }
        XCTAssertFalse(model.canSend, "sending now would leave the images out")
        XCTAssertFalse(model.canAddScreenshots)
        model.addScreenshots([PendingScreenshot(data: Data([1]), fileName: "other", mimeType: "image/png")])
        gate.signal()
        gate.signal()
        await attaching.value
        XCTAssertEqual(model.draft.screenshots.map(\.fileName), ["old0.png", "other", "1"])
        XCTAssertEqual(model.attachmentNotice, "You can attach up to 3 screenshots.")
        XCTAssertTrue(model.canSend)
    }

    func testTheDefaultLoaderReadsTheFile() async {
        let model = FeedbackViewModel(service: MockFeedbackService())
        await model.attachScreenshots(from: urls("missing.png"))
        XCTAssertTrue(model.draft.screenshots.isEmpty)
        XCTAssertEqual(model.attachmentNotice, "Skipped 1 file. Attach working images under 10 MB.")
    }
}
