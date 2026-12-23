import AppKit
import MinorLog
import Observation

/// Checks GitHub Releases of the repository in Info.plist key `MinorUpdateRepository` (`owner/repo`)
/// and installs the asset `<AppName>-<version>.zip`. Disabled for unsigned builds.
@MainActor
@Observable
public final class Updater {
    public enum State: Equatable, Sendable {
        case unavailable(String)
        case idle
        case checking
        case upToDate
        case available(SemanticVersion, notes: String?)
        /// Fraction 0...1, nil while the size is unknown.
        case downloading(Double?)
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

    public static let infoKey = "MinorUpdateRepository"
    public static let checkInterval: TimeInterval = 3600

    public private(set) var state: State
    public private(set) var releasePage: URL?
    /// When GitHub was last asked, successfully or not.
    public private(set) var lastCheck: Date?
    /// Why the last check failed, nil when it succeeded. Kept across launches.
    public private(set) var lastCheckFailure: String?
    private var lastSuccess: Date?
    public var automaticChecks: Bool {
        didSet { defaults.set(automaticChecks, forKey: Keys.automatic) }
    }

    /// Install a found update without a click (the app restarts). Needs `automaticChecks`. On by default.
    public var automaticInstall: Bool {
        didSet { defaults.set(automaticInstall, forKey: Keys.install) }
    }
    /// One switch for both `automaticChecks` and `automaticInstall`.
    public var automaticUpdates: Bool {
        get { automaticChecks && automaticInstall }
        set {
            automaticChecks = newValue
            automaticInstall = newValue
        }
    }

    /// Return false while a restart would hurt (for example during playback). The install waits for the next hour.
    public var canInstallNow: @MainActor () -> Bool = { true }

    /// Gets what the user should be told once about an update, see `presentNotices(labels:)`.
    public var onNotice: (@MainActor (UpdateNotice) -> Void)?

    private let client: GitHubReleaseClient?
    private let installer: UpdateInstaller?
    private let assetPrefix: String
    private let defaults: UserDefaults
    private var pendingRelease: GitHubRelease?
    private var scheduler: Task<Void, Never>?
    private let log = Log.logger("Updater")

    private enum Keys {
        static let automatic = "MinorUpdater.automaticChecks"
        static let install = "MinorUpdater.automaticInstall"
        /// The last successful check, the key is older than the failures.
        static let lastCheck = "MinorUpdater.lastCheck"
        static let lastAttempt = "MinorUpdater.lastAttempt"
        static let failure = "MinorUpdater.lastFailure"
        static let reportedFailure = "MinorUpdater.reportedFailure"
    }

    public init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        automaticChecks = defaults.object(forKey: Keys.automatic) as? Bool ?? true
        automaticInstall = defaults.object(forKey: Keys.install) as? Bool ?? true
        let success = defaults.object(forKey: Keys.lastCheck) as? Date
        lastSuccess = success
        lastCheck = defaults.object(forKey: Keys.lastAttempt) as? Date ?? success
        lastCheckFailure = defaults.string(forKey: Keys.failure)
        assetPrefix = bundle.bundleURL.deletingPathExtension().lastPathComponent
        switch Self.configure(bundle) {
        case .success(let installer, let client):
            state = .idle
            self.installer = installer
            self.client = client
        case .failure(let reason):
            state = .unavailable(reason)
            installer = nil
            client = nil
        }
    }

    private enum Configuration {
        case success(UpdateInstaller, GitHubReleaseClient)
        case failure(String)
    }

    private static func configure(_ bundle: Bundle) -> Configuration {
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

    public var isAvailable: Bool { installer != nil }

    /// Checks on launch and then every hour.
    public func startAutomaticChecks() {
        guard let installer, scheduler == nil else { return }
        if let notice = PendingUpdate.takeNotice(from: defaults, running: installer.currentVersion) {
            report(notice)
        }
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkIfDue()
                await self?.installIfAllowed()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    public func checkForUpdates() async {
        guard let client, let installer, !state.isBusy else { return }
        state = .checking
        do {
            let release = try await client.latest()
            defaults.set(Date.now, forKey: Keys.lastCheck)
            defaults.set(Date.now, forKey: Keys.lastAttempt)
            defaults.removeObject(forKey: Keys.failure)
            lastSuccess = .now
            lastCheck = .now
            lastCheckFailure = nil
            releasePage = release.pageURL
            if let version = release.version, version > installer.currentVersion {
                pendingRelease = release
                state = .available(version, notes: release.notes)
                log.info("Update \(version, privacy: .public) available")
            } else {
                state = .upToDate
            }
        } catch {
            defaults.set(Date.now, forKey: Keys.lastAttempt)
            defaults.set(error.localizedDescription, forKey: Keys.failure)
            lastCheck = .now
            lastCheckFailure = error.localizedDescription
            fail(error)
        }
    }

    /// The manual action: checks and installs a newer version at once. When `canInstallNow` says no,
    /// the version stays `.available` and the hourly automatic install picks it up.
    public func checkAndInstall() async {
        await checkForUpdates()
        if case .available = state, canInstallNow() { await installUpdate() }
    }

    /// False when the app folder is read-only for the user (e.g. /Applications on a managed Mac).
    /// The update then goes to ~/Applications, or to the original place with an administrator password.
    public var canInstallInPlace: Bool { installer?.isLocationWritable ?? true }

    /// The hourly install never moves the app or asks for a password, only a click does.
    private var canInstallUnattended: Bool {
        guard let installer else { return false }
        return installer.isTranslocated || installer.isLocationWritable
    }

    /// Downloads, verifies, replaces the bundle and relaunches. A translocated app reports `.translocated`.
    /// When the app location is not writable the new version is installed into ~/Applications and started from
    /// there, and only if that fails too the administrator is asked to replace the app where it is.
    public func installUpdate() async {
        guard let installer, let release = pendingRelease, let version = release.version else { return }
        guard !installer.isTranslocated else {
            log.info("The app is translocated, the quarantine mark can be removed")
            state = .translocated
            return
        }
        let name = "\(assetPrefix)-\(version).zip"
        guard let asset = release.assets.first(where: { $0.name == name }) else {
            fail(UpdateError.assetMissing(name))
            return
        }

        guard let repository = client?.repository, asset.isDownloadable(from: repository) else {
            fail(UpdateError.insecureDownload(asset.downloadURL))
            return
        }

        state = .downloading(nil)
        do {
            let staged = try await installer.stage(asset) { [weak self] fraction in
                Task { @MainActor in
                    if case .downloading = self?.state { self?.state = .downloading(fraction) }
                }
            }
            defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
            state = .installing
            let relaunchURL: URL
            do {
                relaunchURL = try await installer.installPreferringUserFolder(staged)
            } catch UpdateError.adminCancelled {
                log.info("The administrator password was not given")
                state = .available(version, notes: release.notes)
                return
            }
            PendingUpdate(from: installer.currentVersion, to: version, page: release.pageURL).save(to: defaults)
            try installer.scheduleRelaunch(of: relaunchURL)
            log.info("Installed \(version, privacy: .public), relaunching")
            quitFromRunLoop()
            try? await Task.sleep(for: .seconds(3))
            if state == .installing { state = .restartNeeded }
        } catch {
            fail(error)
        }
    }

    /// For `.translocated`: removes the quarantine mark from the app in its real place and reopens it from there.
    public func removeQuarantineAndRestart() async {
        guard let installer, state == .translocated else { return }
        guard let original = installer.originalURL else {
            fail(UpdateError.translocated)
            return
        }
        do {
            try UpdateInstaller.removeQuarantine(at: original)
            try installer.scheduleRelaunch(of: original)
            log.info("Quarantine removed, relaunching")
            state = .installing
            quitFromRunLoop()
            try? await Task.sleep(for: .seconds(3))
            if state == .installing { state = .restartNeeded }
        } catch {
            fail(error)
        }
    }

    private func installIfAllowed() async {
        guard automaticChecks, automaticInstall, case .available = state, canInstallNow(),
              canInstallUnattended else { return }
        log.info("Installing the update automatically")
        await installUpdate()
        if case .failed(let reason) = state, let version = pendingRelease?.version {
            report(.failed(version, reason: reason, page: releasePage))
        }
    }

    /// A failed version is reported once, the install is retried every hour.
    func report(_ notice: UpdateNotice) {
        if case .failed(let version, _, _) = notice {
            guard defaults.string(forKey: Keys.reportedFailure) != version.description else { return }
            defaults.set(version.description, forKey: Keys.reportedFailure)
        }
        onNotice?(notice)
    }

    private func checkIfDue() async {
        guard automaticChecks else { return }
        let last = lastSuccess ?? .distantPast
        // A minute of tolerance, so a loop that wakes a little early does not skip a whole hour.
        if Date.now.timeIntervalSince(last) >= Self.checkInterval - 60 {
            await checkForUpdates()
        }
    }

    private func fail(_ error: Error) {
        log.error("Update failed: \(error.localizedDescription, privacy: .public)")
        state = .failed(error.localizedDescription)
    }
}
