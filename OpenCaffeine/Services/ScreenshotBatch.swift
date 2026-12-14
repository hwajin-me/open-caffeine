import Foundation

/// The result of reading the image files the user picked.
struct ScreenshotBatch: Equatable {
    /// Images ready to attach, never more than there was room for.
    private(set) var accepted: [PendingScreenshot] = []
    /// Files that were read but can't be used.
    private(set) var rejectedCount = 0
    /// Files left unread because every slot was taken.
    private(set) var unreadCount = 0

    /// Reads files in order until `slots` images are found. A file that can't be used
    /// doesn't take a slot, so the next one gets its chance.
    static func load(_ urls: [URL], slots: Int, using load: (URL) -> PendingScreenshot?) -> ScreenshotBatch {
        var batch = ScreenshotBatch()
        for url in urls {
            if batch.accepted.count >= slots {
                batch.unreadCount += 1
            } else if let shot = load(url) {
                batch.accepted.append(shot)
            } else {
                batch.rejectedCount += 1
            }
        }
        return batch
    }
}
