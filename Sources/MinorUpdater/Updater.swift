import AppKit
import MinorLog
import Observation

/// Checks GitHub Releases of the repository in Info.plist key `MinorUpdateRepository` (`owner/repo`)
/// and installs the asset `<AppName>-<version>.zip`. Disabled for unsigned builds.
@MainActor
@Observable
public final class Updater {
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

    /// Download a found update and install it when the app quits. The app never restarts by itself.
    /// Needs `automaticChecks`. On by default.
    public var automaticInstall: Bool {
        didSet {
            defaults.set(automaticInstall, forKey: Keys.install)
            if !automaticInstall { discardPrepared() }
        }
    }
    /// One switch for both `automaticChecks` and `automaticInstall`.
    public var automaticUpdates: Bool {
        get { automaticChecks && automaticInstall }
        set {
            automaticChecks = newValue
            automaticInstall = newValue
        }
    }

    /// The newer version to offer in the window of the app, nil when there is none.
    /// It stays while the app checks again.
    public private(set) var waiting: WaitingUpdate?
    /// The user closed the reminder of this day, it comes back the next one.
    private var reminderClosedOn: Int?
    /// The update waits for so long that the app shows a bar instead of a button.
    public var showsReminder: Bool { waiting.map { $0.isOverdue && $0.days != reminderClosedOn } ?? false }

    /// The app quits to start again in the new version, so it should keep its windows for the next launch.
    public private(set) var isRestarting = false

    /// Asked before the user's restart, for example when it would end running work. Unsaved documents belong
    /// to `applicationShouldTerminate`, which is asked too.
    @ObservationIgnored public var confirmRestart: @MainActor () async -> Bool = { true }

    /// Gets what the user should be told once about an update, see `presentNotices(labels:)`.
    public var onNotice: (@MainActor (UpdateNotice) -> Void)?

    private let client: GitHubReleaseClient?
    private let installer: UpdateInstaller?
    private let assetPrefix: String
    private let defaults: UserDefaults
    private var pendingRelease: GitHubRelease?
    /// The verified app in the folder of updates.
    private var prepared: Prepared?
    @ObservationIgnored private var quitObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var isAsking = false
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

    init(installer: UpdateInstaller, client: GitHubReleaseClient, defaults: UserDefaults) {
        self.defaults = defaults
        automaticChecks = true
        automaticInstall = true
        assetPrefix = installer.bundleURL.deletingPathExtension().lastPathComponent
        state = .idle
        self.installer = installer
        self.client = client
    }

    public var isAvailable: Bool { installer != nil }

    /// Checks on launch and then every hour. A downloaded update is installed when the app quits.
    public func startAutomaticChecks() {
        guard let installer, scheduler == nil else { return }
        if let notice = PendingUpdate.takeNotice(from: defaults, running: installer.currentVersion) {
            report(notice)
        }
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.installOnQuit() }
        }
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkIfDue()
                await self?.prepareIfAllowed()
                self?.countDays()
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
            found(release, running: installer.currentVersion)
        } catch {
            defaults.set(Date.now, forKey: Keys.lastAttempt)
            defaults.set(error.localizedDescription, forKey: Keys.failure)
            lastCheck = .now
            lastCheckFailure = error.localizedDescription
            fail(error)
        }
    }

    func found(_ release: GitHubRelease, running: SemanticVersion) {
        guard let version = release.version, version > running else {
            // Also when the prepared version was withdrawn.
            pendingRelease = nil
            discardPrepared()
            WaitingSince.clear(in: defaults)
            state = .upToDate
            return
        }
        pendingRelease = release
        if prepared?.version == version {
            state = .ready(version)
            return
        }
        state = .available(version, notes: release.notes)
        log.info("Update \(version, privacy: .public) available")
        // It cannot be installed on quit, so it is offered before the download.
        if !canInstallInPlace { offer(version, page: release.pageURL, installsOnQuit: false) }
    }
}

// MARK: Installing

extension Updater {
    struct Prepared {
        let app: URL
        let version: SemanticVersion
        let page: URL?
    }

    /// The manual action: checks, downloads a newer version and restarts into it.
    public func checkAndInstall() async {
        await checkForUpdates()
        switch state {
        case .available:
            await prepare()
            if case .ready = state { await restart() }
        case .ready: await restart()
        default: break
        }
    }

    /// The user's click on the offered update. Downloads it first when it is not ready yet.
    public func restartAndUpdate() async {
        // A newer version than the downloaded one may be offered meanwhile.
        if prepared == nil || prepared?.version != waiting?.version {
            guard !state.isBusy else { return }
            if pendingRelease == nil { await checkForUpdates() }
            await prepare()
            // The click came from the window of the app, which does not show the state.
            let failure: String? = switch state {
            case .failed(let reason): reason
            case .translocated: UpdateError.translocated.localizedDescription
            default: nil
            }
            if let failure {
                if let version = pendingRelease?.version ?? waiting?.version {
                    onNotice?(.failed(version, reason: failure, page: releasePage))
                }
                return
            }
        }
        await restart()
    }

    /// False when the app folder is read-only for the user (e.g. /Applications on a managed Mac).
    /// The update then goes to ~/Applications, or to the original place with an administrator password,
    /// and only after a click.
    public var canInstallInPlace: Bool { installer?.isLocationWritable ?? true }

    /// Downloads and verifies the found version. A translocated app reports `.translocated`.
    func prepare() async {
        guard let installer, let release = pendingRelease, let version = release.version, !state.isBusy,
              prepared?.version != version else { return }
        guard !installer.isTranslocated else {
            log.info("The app is translocated, the quarantine mark can be removed")
            state = .translocated
            return
        }
        state = .downloading(nil)
        do {
            var app = await installer.keptApp(version)
            if app == nil {
                let name = "\(assetPrefix)-\(version).zip"
                guard let asset = release.assets.first(where: { $0.name == name }) else {
                    throw UpdateError.assetMissing(name)
                }
                guard let repository = client?.repository, asset.isDownloadable(from: repository) else {
                    throw UpdateError.insecureDownload(asset.downloadURL)
                }
                app = try await installer.stage(asset, version: version) { [weak self] fraction in
                    Task { @MainActor in
                        if case .downloading = self?.state { self?.state = .downloading(fraction) }
                    }
                }
            }
            guard let app else { return }
            prepared = Prepared(app: app, version: version, page: release.pageURL)
            installer.removeKept(except: version) // only now, a quit in the meantime installs the older one
            state = .ready(version)
            offer(version, page: release.pageURL, installsOnQuit: canInstallInPlace && automaticUpdates)
            log.info("Update \(version, privacy: .public) is ready")
        } catch {
            fail(error)
        }
    }

    /// Asks the app and quits. The new version is put in place as the last thing before the end.
    private func restart() async {
        guard let installer, let update = prepared, !isAsking, !isRestarting else { return }
        isAsking = true
        let confirmed = await confirmRestart()
        isAsking = false
        guard confirmed else { return }
        defaults.removeObject(forKey: Keys.reportedFailure) // the user waits for the result
        if canInstallInPlace {
            isRestarting = true
            // Terminating returns only when the user cancelled it. A later quit must not reopen the app then.
            quitFromRunLoop { [weak self] in
                NSApp.terminate(nil)
                self?.isRestarting = false
            }
            return
        }
        // The password dialog needs a living app, so here the new version is installed before the quit.
        state = .installing
        do {
            let app = try await installer.installPreferringUserFolder(update.app)
            prepared = nil
            waiting = nil
            PendingUpdate(from: installer.currentVersion, to: update.version, page: update.page).save(to: defaults)
            try installer.scheduleRelaunch(of: app)
            isRestarting = true
            quitFromRunLoop { [weak self] in
                NSApp.terminate(nil)
                self?.isRestarting = false
                self?.state = .restartNeeded
            }
        } catch UpdateError.adminCancelled {
            log.info("The administrator password was not given")
            state = .ready(update.version)
        } catch {
            prepared = nil
            fail(error)
            onNotice?(.failed(update.version, reason: error.localizedDescription, page: update.page))
        }
    }

    /// Puts the prepared version in place of the app that is about to end. Runs by itself when the app terminates.
    /// An app that opens itself again calls it before that, a second call does nothing.
    public func installOnQuit() {
        guard let installer, let update = prepared, canInstallInPlace, isRestarting || automaticUpdates else { return }
        // Another running copy would lose its files. The version stays prepared for the last one.
        guard isRestarting || !installer.isRunningElsewhere else { return }
        prepared = nil
        var record = PendingUpdate(from: installer.currentVersion, to: update.version, page: update.page)
        do {
            try installer.installKept(update.app)
            log.info("Installed \(update.version, privacy: .public)")
        } catch {
            log.error("Update on quit failed: \(error.localizedDescription, privacy: .public)")
            record.reason = error.localizedDescription
        }
        record.save(to: defaults)
        if isRestarting { try? installer.scheduleRelaunch() }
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
            quitFromRunLoop { [weak self] in
                NSApp.terminate(nil)
                self?.state = .restartNeeded
            }
        } catch {
            fail(error)
        }
    }

    private func prepareIfAllowed() async {
        guard automaticUpdates, case .available = state, let installer,
              installer.isTranslocated || installer.isLocationWritable else { return }
        await prepare()
        guard automaticUpdates else { // switched off during the download, which may have failed by that
            discardPrepared()
            state = .idle
            return
        }
        if case .failed(let reason) = state, let version = pendingRelease?.version {
            report(.failed(version, reason: reason, page: releasePage))
        }
    }

    private func offer(_ version: SemanticVersion, page: URL?, installsOnQuit: Bool) {
        guard let installer else { return }
        let since = WaitingSince.date(for: installer.currentVersion, in: defaults)
        waiting = WaitingUpdate(
            version: version, page: page, installsOnQuit: installsOnQuit, days: WaitingUpdate.days(since: since)
        )
    }

    private func countDays() {
        guard let waiting else { return }
        offer(waiting.version, page: waiting.page, installsOnQuit: waiting.installsOnQuit)
    }

    /// Hides the reminder until the next day.
    public func closeReminder() { reminderClosedOn = waiting?.days }

    private func discardPrepared() {
        prepared = nil
        waiting = nil
        if case .ready = state { state = .idle }
        installer?.removeKept()
    }

    #if DEBUG
    /// Shows an offered update without a release, for snapshots of the app.
    public func simulateWaiting(_ version: SemanticVersion, days: Int) {
        waiting = WaitingUpdate(version: version, page: nil, installsOnQuit: true, days: days)
    }
    #endif

    /// A failed version is reported once, the download is retried every hour.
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
