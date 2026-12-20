import Foundation

/// Notices that the app was deleted while the helper runs.
///
/// An update replaces the bundle and may leave it missing for a moment, so it only
/// counts as gone when it is missing twice in a row.
struct AppBundleWatch {
    let bundle: URL
    private var wasMissing = false
    private let executable: URL
    private let startedFrom: UInt64?

    /// - Parameter executable: The helper's own path when it started. `nil` if that
    ///   isn't inside an app.
    init?(executable: URL) {
        // Open Caffeine.app/Contents/MacOS/OpenCaffeineHelper
        let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard bundle.pathExtension == "app" else { return nil }
        self.bundle = bundle
        self.executable = executable
        startedFrom = Self.fileNumber(of: executable)
    }

    /// An update put another file where this process was started from.
    var isReplaced: Bool {
        guard let current = Self.fileNumber(of: executable) else { return false }  // maybe being replaced
        return current != startedFrom
    }

    private static func fileNumber(of file: URL) -> UInt64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        return attributes?[.systemFileNumber] as? UInt64
    }

    mutating func isGone(exists: Bool) -> Bool {
        defer { wasMissing = !exists }
        return wasMissing && !exists
    }
}
