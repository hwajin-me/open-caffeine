import Foundation

/// Notices that the app was deleted while the helper runs.
///
/// An update replaces the bundle and may leave it missing for a moment, so it only
/// counts as gone when it is missing twice in a row.
struct AppBundleWatch {
    let bundle: URL
    private var wasMissing = false

    /// - Parameter executable: The helper's own path when it started. `nil` if that
    ///   isn't inside an app.
    init?(executable: URL) {
        // Open Caffeine.app/Contents/MacOS/OpenCaffeineHelper
        let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard bundle.pathExtension == "app" else { return nil }
        self.bundle = bundle
    }

    mutating func isGone(exists: Bool) -> Bool {
        defer { wasMissing = !exists }
        return wasMissing && !exists
    }
}
