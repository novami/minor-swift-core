import Foundation

public enum UpdateError: LocalizedError, Equatable {
    case invalidRepository(String)
    case http(Int)
    case assetMissing(String)
    case insecureDownload(URL)
    case digestMismatch
    case digestMissing
    case archiveInvalid
    case signatureInvalid(OSStatus)
    case bundleMismatch
    case notNewer
    case notWritable
    case translocated
    case quarantineNotRemoved(String)
    case adminCancelled
    case adminFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRepository(let repository): "Invalid update repository: \(repository)"
        case .http(let status): "Update server responded with HTTP \(status)"
        case .assetMissing(let name): "Release has no asset named \(name)"
        case .insecureDownload(let url): "Refusing to download the update from \(url.absoluteString)"
        case .digestMismatch: "Downloaded file checksum does not match"
        case .digestMissing: "The release does not state a checksum of the download"
        case .archiveInvalid: "Downloaded archive does not contain an application"
        case .signatureInvalid(let status): "Update signature is not valid (OSStatus \(status))"
        case .bundleMismatch: "Downloaded application has a different bundle identifier"
        case .notNewer: "Downloaded version is not newer than the installed one"
        case .notWritable: "The application location is not writable"
        case .translocated:
            "The app runs from a temporary read-only copy and its location could not be found. "
                + "Quit it, run in Terminal: xattr -dr com.apple.quarantine /Applications/<name>.app and open it again."
        case .adminCancelled: "The administrator password was not given"
        case .adminFailed(let message): "Could not install as administrator: \(message)"
        case .quarantineNotRemoved(let path):
            "Could not remove the quarantine mark. "
                + "Quit the app, run in Terminal: xattr -dr com.apple.quarantine \(path) and open it again."
        }
    }
}
