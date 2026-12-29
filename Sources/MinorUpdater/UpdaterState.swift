import Foundation

extension Updater {
    public enum State: Equatable, Sendable {
        case unavailable(String)
        case idle
        case checking
        case upToDate
        case available(SemanticVersion, notes: String?)
        /// Fraction 0...1, nil while the size is unknown.
        case downloading(Double?)
        /// Downloaded and verified. It is installed when the app quits, see `waiting`.
        case ready(SemanticVersion)
        case installing
        /// The app runs from a temporary read-only copy (the downloaded app still carries the quarantine mark),
        /// so it cannot replace itself. `removeQuarantineAndRestart()` fixes it.
        case translocated
        /// Installed on disk, but the app did not quit (e.g. waiting for an answer about unsaved work).
        case restartNeeded
        case failed(String)

        var isFailed: Bool {
            if case .failed = self { true } else { false }
        }

        public var isBusy: Bool {
            switch self {
            case .checking, .downloading, .installing: true
            default: false
            }
        }
    }

    /// What the bundle says about updates, or why it cannot have them.
    enum Configuration {
        case success(UpdateInstaller, GitHubReleaseClient)
        case failure(String)
    }

    static func configure(_ bundle: Bundle) -> Configuration {
        let repository = bundle.object(forInfoDictionaryKey: infoKey) as? String ?? ""
        guard repository.split(separator: "/").count == 2, !repository.contains("$") else {
            return .failure("Missing \(infoKey) in Info.plist")
        }
        let rawVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard let version = rawVersion.flatMap(SemanticVersion.init) else {
            return .failure("CFBundleShortVersionString is not major.minor.patch")
        }
        guard let teamID = CodeSignature.teamIdentifierOfRunningApp(), let identifier = bundle.bundleIdentifier else {
            return .failure("Updates are disabled for unsigned builds")
        }
        let installer = UpdateInstaller(
            bundleURL: bundle.bundleURL, bundleIdentifier: identifier, teamID: teamID, currentVersion: version
        )
        return .success(installer, GitHubReleaseClient(repository: repository))
    }
}
