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

    init(id: UUID = UUID(), data: Data, fileName: String, mimeType: String) {
        self.id = id
        self.data = data
        self.fileName = fileName
        self.mimeType = mimeType
    }

    /// Largest image accepted, in bytes (10 MB).
    static let maxFileSize = 10 * 1024 * 1024

    /// Reads an image file, or returns nil if its type isn't supported, it is too big
    /// or it isn't a working image. Checks the size first, so an oversized file is
    /// never loaded into memory.
    static func load(from url: URL) -> PendingScreenshot? {
        guard let mimeType = imageMimeType(forPathExtension: url.pathExtension),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maxFileSize,
              let data = try? Data(contentsOf: url),
              isImage(data) else { return nil }
        return PendingScreenshot(data: data, fileName: url.lastPathComponent, mimeType: mimeType)
    }

    /// Whether the data can be drawn as a picture. Decodes a small version of it, as
    /// a damaged file can still have a good header.
    static func isImage(_ data: Data) -> Bool {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64
        ] as CFDictionary
        return CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) } != nil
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
        if value.contains(" ") { return false }
        guard let atIndex = value.firstIndex(of: "@"), atIndex != value.startIndex else {
            return false
        }
        guard value.firstIndex(of: "@") == value.lastIndex(of: "@") else {
            return false
        }
        let domain = value[value.index(after: atIndex)...]
        guard !domain.isEmpty, domain.contains(".") else { return false }
        return domain.first != "." && domain.last != "."
    }

    var canSend: Bool {
        isSendable && emailIsValid && screenshots.count <= FeedbackDraft.maxScreenshots
    }
}
