import CryptoKit
import AppKit

/// Downloads, verifies and swaps the app bundle. All checks run before anything on disk is replaced.
struct UpdateInstaller: Sendable {
    let bundleURL: URL
    let bundleIdentifier: String
    let teamID: String
    let currentVersion: SemanticVersion
    /// Where a verified update waits for the end of the app. Not a temporary folder, the system empties those
    /// after three days.
    var keptFolder: URL
    /// What the signature of an update must meet.
    var requirement: String

    init(bundleURL: URL, bundleIdentifier: String, teamID: String, currentVersion: SemanticVersion) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        self.teamID = teamID
        self.currentVersion = currentVersion
        keptFolder = URL.cachesDirectory.appending(path: bundleIdentifier).appending(path: "MinorUpdater")
        requirement = CodeSignature.requirement(identifier: bundleIdentifier, teamID: teamID)
    }

    /// macOS runs a quarantined app that was not moved by Finder from a read-only copy (App Translocation).
    static func isTranslocated(_ path: String) -> Bool { path.contains("/AppTranslocation/") }

    var isTranslocated: Bool { Self.isTranslocated(bundleURL.path) }

    /// Where the app was before macOS translocated it: the system's answer, else the usual folders.
    var originalURL: URL? {
        if let url = Self.systemOriginalURL(of: bundleURL), !Self.isTranslocated(url.path) { return url }
        let name = bundleURL.lastPathComponent
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = [URL(filePath: "/Applications"), home.appending(path: "Applications")]
        return folders.map { $0.appending(path: name) }.first {
            Bundle(url: $0)?.bundleIdentifier == bundleIdentifier
        }
    }

    /// `SecTranslocateCreateOriginalPathForURL` is private, looked up at run time so a missing one is no error.
    private static func systemOriginalURL(of url: URL) -> URL? {
        typealias Function = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let name = "SecTranslocateCreateOriginalPathForURL"
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        let function = unsafeBitCast(symbol, to: Function.self)
        return function(url as CFURL, nil)?.takeRetainedValue() as URL?
    }

    /// Removes the quarantine mark from the bundle and everything in it. Files without it are fine.
    static func removeQuarantine(at url: URL) throws {
        let manager = FileManager.default
        var paths = [url.path]
        if let files = manager.enumerator(atPath: url.path) {
            paths += files.compactMap { ($0 as? String).map { url.appending(path: $0).path } }
        }
        for path in paths where removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW) != 0 && errno != ENOATTR {
            throw UpdateError.quarantineNotRemoved(url.path)
        }
    }

    var isLocationWritable: Bool {
        let manager = FileManager.default
        return manager.isWritableFile(atPath: bundleURL.path)
            && manager.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path)
    }

    /// Another copy of the app runs besides this process.
    @MainActor
    var isRunningElsewhere: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
    }

    private func keptURL(_ version: SemanticVersion) -> URL {
        keptFolder.appending(path: version.description).appending(path: bundleURL.lastPathComponent)
    }

    /// The version downloaded before, for example when the app crashed or the Mac was turned off meanwhile.
    @concurrent
    func keptApp(_ version: SemanticVersion) async -> URL? {
        let app = keptURL(version)
        guard FileManager.default.fileExists(atPath: app.path), (try? verify(app)) == version else { return nil }
        return app
    }

    func removeKept(except version: SemanticVersion) {
        let manager = FileManager.default
        let all = (try? manager.contentsOfDirectory(at: keptFolder, includingPropertiesForKeys: nil)) ?? []
        for old in all where old.lastPathComponent != version.description { try? manager.removeItem(at: old) }
    }

    func removeKept() { try? FileManager.default.removeItem(at: keptFolder) }

    /// Downloads the version and returns the verified app, kept until the app quits.
    @concurrent
    func stage(
        _ asset: GitHubReleaseAsset, version: SemanticVersion, progress: @escaping @Sendable (Double?) -> Void
    ) async throws -> URL {
        // The checksum is required: a release without one is not installed.
        guard let digest = asset.digest, digest.lowercased().hasPrefix("sha256:") else {
            throw UpdateError.digestMissing
        }
        let archive = try await Self.download(asset.downloadURL, expectedSize: asset.size, progress: progress)
        defer { try? FileManager.default.removeItem(at: archive) }

        let expected = digest.dropFirst("sha256:".count).lowercased()
        guard try Self.sha256(of: archive) == expected else {
            throw UpdateError.digestMismatch
        }

        let manager = FileManager.default
        let unpacked = keptFolder.appending(path: "unpacked-\(UUID().uuidString)")
        try manager.createDirectory(at: unpacked, withIntermediateDirectories: true)
        // Whatever fails below must not leave the unpacked download behind.
        defer { try? manager.removeItem(at: unpacked) }
        try await Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])
        let contents = try manager.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
        guard let app = contents.first(where: { $0.pathExtension == "app" }) else { throw UpdateError.archiveInvalid }
        guard try verify(app) == version else { throw UpdateError.archiveInvalid }

        let kept = keptURL(version)
        try manager.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? manager.removeItem(at: kept) // a damaged one, a good one is not downloaded again
        try manager.moveItem(at: app, to: kept)
        return kept
    }

    /// Streams the archive to a temporary file and reports the fraction already received.
    static func download(
        _ url: URL, expectedSize: Int, progress: @escaping @Sendable (Double?) -> Void
    ) async throws -> URL {
        let guardian = DownloadGuard(expectedSize: expectedSize, progress: progress)
        let location: URL
        let response: URLResponse
        do {
            (location, response) = try await URLSession.shared.download(from: url, delegate: guardian)
        } catch {
            throw guardian.failure ?? error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            try? FileManager.default.removeItem(at: location)
            throw UpdateError.http(status)
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: location.path)[.size] as? Int) ?? -1
        guard size == expectedSize else {
            try? FileManager.default.removeItem(at: location)
            throw UpdateError.digestMismatch
        }
        progress(1)
        return location
    }

    /// Checks the signature, the bundle ID and that the version is newer. Returns the version.
    @discardableResult
    func verify(_ app: URL) throws -> SemanticVersion {
        try CodeSignature.verify(bundle: app, requirement: requirement)
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == bundleIdentifier else { throw UpdateError.bundleMismatch }
        guard let raw = info?["CFBundleShortVersionString"] as? String,
              let version = SemanticVersion(raw), version > currentVersion
        else { throw UpdateError.notNewer }
        return version
    }

    /// Swaps in the app that waited since the download. It is checked again, days may have passed.
    /// The swap is a rename next to the check, so an end in the middle leaves the old app whole.
    func installKept(_ app: URL) throws {
        guard isLocationWritable else { throw UpdateError.notWritable }
        let manager = FileManager.default
        // On the volume of the installed app.
        let folder = try manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundleURL, create: true
        )
        defer { try? manager.removeItem(at: folder) }
        let checked = folder.appending(path: bundleURL.lastPathComponent)
        try manager.moveItem(at: app, to: checked)
        try verify(checked)
        _ = try manager.replaceItemAt(bundleURL, withItemAt: checked)
        removeKept()
    }

    /// Where the app goes when its own folder is read-only.
    var userApplicationsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")
            .appending(path: bundleURL.lastPathComponent)
    }

    /// Installs where the app is, else into ~/Applications, else as administrator in the original place.
    /// Returns the app to relaunch.
    /// Runs off the main actor, the copy and the password dialog can take long.
    @concurrent
    func installPreferringUserFolder(_ stagedApp: URL) async throws -> URL {
        try verify(stagedApp)
        if isLocationWritable {
            try installKept(stagedApp)
            return bundleURL
        }
        do {
            return try installToUserApplications(stagedApp)
        } catch {
            try installAsAdministrator(stagedApp)
            return bundleURL
        }
    }

    func installToUserApplications(_ stagedApp: URL) throws -> URL {
        let manager = FileManager.default
        let destination = userApplicationsURL
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: stagedApp)
        } else {
            try manager.moveItem(at: stagedApp, to: destination)
        }
        return destination
    }

    /// Copies the app next to the target, checks the copy and only then swaps it in. Run as root, the copy belongs
    /// to root, so nothing of the user can change it after the check. The old app returns when the swap fails.
    /// Arguments: the installed app, the new app, the code requirement.
    static let replaceScript = """
        umask 022
        work=$(/usr/bin/mktemp -d "$1.XXXXXX") || exit 1
        trap '/bin/rm -rf "$work"' EXIT
        /bin/cp -R "$2" "$work/new.app" || exit 1
        [ ! -L "$work/new.app" ] || exit 1
        /usr/bin/codesign --verify --deep --strict --all-architectures -R "=$3" "$work/new.app" || exit 1
        /bin/mv "$1" "$work/old.app" || exit 1
        /bin/mv "$work/new.app" "$1" && exit 0
        /bin/mv "$work/old.app" "$1" || trap - EXIT
        exit 1
        """

    /// The signature `stage` asked for and a newer version, so an older signed app cannot be slipped in either.
    var replaceRequirement: String {
        requirement
            + " and info[CFBundleShortVersionString] > \"\(currentVersion)\""
    }

    /// Replaces the app in its place after the system asks for an administrator password.
    /// The paths travel as arguments, never inside the script text.
    func installAsAdministrator(_ stagedApp: URL) throws {
        let script = """
        on run argv
            set command to "/bin/sh -c"
            repeat with argument in argv
                set command to command & " " & quoted form of (argument as text)
            end repeat
            do shell script command with administrator privileges
        end run
        """
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = [
            "-e", script, Self.replaceScript, "install", bundleURL.path, stagedApp.path, replaceRequirement
        ]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let message = String(bytes: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return }
        throw message.contains("-128") ? UpdateError.adminCancelled : UpdateError.adminFailed(
            message.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Starts a detached shell that reopens the app once this process exits.
    func scheduleRelaunch(of app: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
            "relaunch", String(ProcessInfo.processInfo.processIdentifier), (app ?? bundleURL).path
        ]
        try process.run()
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func run(_ path: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdateError.archiveInvalid)
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

/// Watches one download: it follows redirects only to GitHub over HTTPS, stops once more than the
/// announced size arrives and reports the fraction received.
final class DownloadGuard: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let expectedSize: Int
    private let progress: @Sendable (Double?) -> Void
    private let lock = NSLock()
    private var reason: UpdateError?

    init(expectedSize: Int, progress: @escaping @Sendable (Double?) -> Void) {
        self.expectedSize = expectedSize
        self.progress = progress
    }

    /// Why the download was stopped, when this guard stopped it.
    var failure: UpdateError? { lock.withLock { reason } }

    /// Release assets are served by github.com and the hosts GitHub redirects them to.
    static func isTrusted(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if Self.isTrusted(request.url) {
            completionHandler(request)
        } else {
            lock.withLock { reason = .insecureDownload(request.url ?? response.url ?? URL(filePath: "/")) }
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > Int64(expectedSize) {
            lock.withLock { reason = .digestMismatch }
            downloadTask.cancel()
            return
        }
        progress(expectedSize > 0 ? min(Double(totalBytesWritten) / Double(expectedSize), 1) : nil)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {}
}
