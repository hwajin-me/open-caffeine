import Foundation
import ImageIO

/// A screenshot already uploaded to Usero (POST /api/screenshots), attached
/// verbatim to a feedback submission's `screenshots` array.
struct ScreenshotRef: Codable, Equatable {
    let fileName: String
    let url: String
    let fileSize: Int
    let width: Int?
    let height: Int?
    let mimeType: String
}

/// A locally-chosen image awaiting upload when the user taps Send.
struct PendingScreenshot: Identifiable, Equatable {
    let id: UUID
    let data: Data
    let fileName: String
    let mimeType: String
    /// Made once while loading: decoding the file again for every redraw stalls typing.
    let thumbnail: CGImage?

    init(id: UUID = UUID(), data: Data, fileName: String, mimeType: String, thumbnail: CGImage? = nil) {
        self.id = id
        self.data = data
        self.fileName = fileName
        self.mimeType = mimeType
        self.thumbnail = thumbnail
    }

    /// Nothing in a screenshot changes after it is made.
    static func == (lhs: PendingScreenshot, rhs: PendingScreenshot) -> Bool { lhs.id == rhs.id }

    /// Largest image accepted, in bytes (10 MB).
    static let maxFileSize = 10 * 1024 * 1024

    /// Reads an image file, or returns nil if its type isn't supported, it is too big
    /// or it isn't a working image. Checks the size first, so an oversized file is
    /// never loaded into memory.
    static func load(from url: URL) -> PendingScreenshot? {
        guard let mimeType = imageMimeType(forPathExtension: url.pathExtension),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= maxFileSize,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        // The file can grow or be replaced between the size check and the read.
        guard let data = try? file.read(upToCount: maxFileSize + 1), data.count <= maxFileSize,
              let thumbnail = thumbnail(of: data) else { return nil }
        return PendingScreenshot(
            data: data, fileName: url.lastPathComponent, mimeType: mimeType, thumbnail: thumbnail
        )
    }

    /// A small version of the picture, or nil if the data can't be drawn: a damaged
    /// file can still have a good header.
    static func thumbnail(of data: Data) -> CGImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,  // upright, as the camera was held
            kCGImageSourceThumbnailMaxPixelSize: 256
        ] as CFDictionary
        return CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
    }

    /// Maps a file extension to an `image/*` MIME type, or nil if unsupported.
    static func imageMimeType(forPathExtension ext: String) -> String? {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        case "tiff", "tif": return "image/tiff"
        default: return nil
        }
    }
}

/// User-facing feedback errors with friendly messages.
enum FeedbackError: LocalizedError, Equatable {
    case validation(String?)
    case domainBlocked
    case server
    case unexpected(Int)
    case network
    case decoding

    var errorDescription: String? {
        switch self {
        case .validation(let detail):
            if let detail {
                return "Some details look off: \(detail)"
            }
            return "Some details look off. Please check and try again."
        case .domainBlocked:
            return "Feedback isn't accepted from this app right now."
        case .server:
            return "Usero ran into a problem. Please try again in a bit."
        case .unexpected(let code):
            return "Unexpected response (\(code)). Please try again."
        case .network:
            return "Couldn't reach Usero. Check your connection and try again."
        case .decoding:
            return "Usero sent back something unexpected."
        }
    }
}

/// The user's in-progress feedback. Owns validation; the UI binds to it.
struct FeedbackDraft: Equatable {
    static let maxScreenshots = 3

    var rating: Int?
    var comment: String
    var email: String
    var screenshots: [PendingScreenshot]

    init(rating: Int? = nil, comment: String = "", email: String = "",
         screenshots: [PendingScreenshot] = []) {
        self.rating = rating
        self.comment = comment
        self.email = email
        self.screenshots = screenshots
    }

    var trimmedComment: String {
        comment.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Usero requires at least one of rating or comment.
    var isSendable: Bool {
        rating != nil || !trimmedComment.isEmpty
    }

    /// Empty is allowed (optional); otherwise it must look like an email.
    var emailIsValid: Bool {
        let value = trimmedEmail
        if value.isEmpty { return true }
        if value.contains(where: \.isWhitespace) { return false }
        guard let atIndex = value.firstIndex(of: "@"), atIndex != value.startIndex else {
            return false
        }
        guard value.firstIndex(of: "@") == value.lastIndex(of: "@") else {
            return false
        }
        let domain = value[value.index(after: atIndex)...]
        let parts = domain.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 && !parts.contains(where: \.isEmpty)
    }

    var canSend: Bool {
        isSendable && emailIsValid && screenshots.count <= FeedbackDraft.maxScreenshots
    }
}
