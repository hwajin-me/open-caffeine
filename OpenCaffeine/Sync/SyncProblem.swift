import Foundation

/// Why the settings couldn't be synced.
enum SyncProblem: Error, Equatable {
    /// Signed out of iCloud, or iCloud Drive is off.
    case driveOff
    /// macOS, or the user in its privacy prompt, refused access.
    case noAccess
    /// The file is in iCloud but couldn't be fetched yet, usually because the Mac is offline.
    case notDownloaded
    /// A later version of the app wrote the file in a format this one can't read.
    case newerVersion
    /// The settings of all Macs together don't fit in the file. It is left as it was.
    case tooLarge
    case failed(String)

    /// Worth trying again by itself. The others wait for the user to do something.
    var mayPass: Bool {
        switch self {
        case .notDownloaded, .failed: return true
        case .driveOff, .noAccess, .newerVersion, .tooLarge: return false
        }
    }

    init(_ error: Error) {
        if let problem = error as? SyncProblem {
            self = problem
            return
        }
        switch error {
        case SyncDocument.FormatError.newerSchema: self = .newerVersion
        case SyncDocument.FormatError.tooLarge: self = .tooLarge
        default: self = Self.system(error)
        }
    }

    private static func system(_ error: Error) -> SyncProblem {
        underlying(error as NSError).lazy.compactMap(known).first
            ?? .failed(error.localizedDescription)
    }

    /// The error and the ones that caused it, outermost first.
    private static func underlying(_ error: NSError) -> [NSError] {
        Array(sequence(first: error) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }.prefix(5))
    }

    private static func known(_ error: NSError) -> SyncProblem? {
        switch error.domain {
        case NSCocoaErrorDomain:
            let code = CocoaError.Code(rawValue: error.code)
            if [.fileReadNoPermission, .fileWriteNoPermission].contains(code) { return .noAccess }
            if [.ubiquitousFileUnavailable, .ubiquitousFileUbiquityServerNotAvailable].contains(code) {
                return .notDownloaded
            }
        case NSPOSIXErrorDomain:
            if [EPERM, EACCES].contains(Int32(error.code)) { return .noAccess }
            // What reading a file that lives only in iCloud gives without a connection.
            if [ETIMEDOUT, EDEADLK, ENETDOWN, ENETUNREACH].contains(Int32(error.code)) { return .notDownloaded }
        case "NSFileProviderErrorDomain":
            return .notDownloaded
        default:
            break
        }
        return nil
    }
}
