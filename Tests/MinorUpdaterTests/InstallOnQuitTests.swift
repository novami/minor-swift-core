import AppKit
import XCTest

@testable import MinorUpdater

/// The way from a found version to the swap on quit, with a download that already lies in the folder of updates.
@MainActor
final class InstallOnQuitTests: XCTestCase {
    private var folder = URL(filePath: "/")
    private var installed = URL(filePath: "/")
    private let old = SemanticVersion(major: 0, minor: 9, patch: 0)
    private let new = SemanticVersion(major: 0, minor: 10, patch: 0)

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "quit \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        installed = try TestApp.make(folder.appending(path: "Test.app"), version: "0.9.0")
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testInstallsOnQuitAndTellsTheNextLaunch() async throws {
        let (updater, defaults) = try makeUpdater()
        _ = try keep("0.10.0")
        updater.found(try release("0.10.0"), running: old)
        XCTAssertNil(updater.waiting, "Nothing is offered before the download")
        await updater.prepare()
        XCTAssertEqual(updater.state, .ready(new))
        XCTAssertEqual(updater.waiting?.version, new)
        XCTAssertEqual(try version(), "0.9.0", "The running app stays as it is")

        updater.installOnQuit()
        XCTAssertEqual(try version(), "0.10.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "Kept").path))
        guard case .installed(old, new, _) = PendingUpdate.takeNotice(from: defaults, running: new) else {
            return XCTFail("The next launch says nothing")
        }
    }

    func testTheEndOfTheAppInstallsByItself() async throws {
        let (updater, _) = try makeUpdater()
        updater.automaticUpdates = false // the start asks GitHub otherwise
        updater.startAutomaticChecks()
        updater.automaticUpdates = true
        _ = try keep("0.10.0")
        updater.found(try release("0.10.0"), running: old)
        await updater.prepare()
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(try version(), "0.10.0")
    }

    func testAnUpdateChangedWhileWaitingIsRefused() async throws {
        let (updater, defaults) = try makeUpdater()
        let kept = try keep("0.10.0")
        updater.found(try release("0.10.0"), running: old)
        await updater.prepare()
        try Data("other".utf8).write(to: kept.appending(path: "Contents/Resources/file"))

        updater.installOnQuit()
        XCTAssertEqual(try version(), "0.9.0")
        guard case .failed(new, .some, _) = PendingUpdate.takeNotice(from: defaults, running: old) else {
            return XCTFail("The reason is not told")
        }
    }

    func testNothingIsInstalledWhenSwitchedOffOrWithdrawn() async throws {
        let (updater, _) = try makeUpdater()
        for withdraw in [true, false] {
            _ = try keep("0.10.0")
            updater.found(try release("0.10.0"), running: old)
            await updater.prepare()
            XCTAssertNotNil(updater.waiting)
            if withdraw {
                updater.found(try release("0.9.0"), running: old)
            } else {
                updater.automaticUpdates = false
            }
            XCTAssertNil(updater.waiting)
            updater.installOnQuit()
            XCTAssertEqual(try version(), "0.9.0")
        }
    }

    /// Without a newer download the click must not fall back to the older version that is ready.
    func testAFailedDownloadOfANewerVersionKeepsTheOlderForTheQuit() async throws {
        let (updater, _) = try makeUpdater()
        _ = try keep("0.10.0")
        updater.found(try release("0.10.0"), running: old)
        await updater.prepare()
        updater.found(try release("0.11.0"), running: old)
        await updater.prepare() // the release has no file to download
        guard case .failed = updater.state else { return XCTFail("The download did not fail") }
        XCTAssertEqual(updater.waiting?.version, new)

        updater.installOnQuit()
        XCTAssertEqual(try version(), "0.10.0")
    }

    func testANewerVersionReplacesTheOlderDownload() async throws {
        let (updater, _) = try makeUpdater()
        let older = try keep("0.10.0")
        updater.found(try release("0.10.0"), running: old)
        await updater.prepare()
        _ = try keep("0.11.0")
        updater.found(try release("0.11.0"), running: old)
        await updater.prepare()
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.path))

        updater.installOnQuit()
        XCTAssertEqual(try version(), "0.11.0")
    }

    /// In a read-only folder a newer version is offered before its download, the click must not install the older one.
    func testAClickInstallsTheOfferedVersionOnly() async throws {
        let (updater, _) = try makeUpdater()
        _ = try keep("0.10.0")
        updater.found(try release("0.10.0"), running: old)
        await updater.prepare()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: installed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installed.path) }
        updater.found(try release("0.11.0"), running: old)
        XCTAssertEqual(updater.waiting?.version.description, "0.11.0")
        var asked = false, notices: [UpdateNotice] = []
        updater.onNotice = { notices.append($0) }
        updater.confirmRestart = {
            asked = true
            return false
        }
        await updater.restartAndUpdate()
        XCTAssertFalse(asked)
        XCTAssertEqual(notices.count, 1)
    }

    /// The toolbar does not show the state, so the click must say why nothing happens.
    func testAClickInATranslocatedAppTellsWhy() async throws {
        installed = try TestApp.make(folder.appending(path: "AppTranslocation/Test.app"), version: "0.9.0")
        let (updater, _) = try makeUpdater()
        var notices: [UpdateNotice] = []
        updater.onNotice = { notices.append($0) }
        updater.found(try release("0.10.0"), running: old)
        await updater.restartAndUpdate()
        XCTAssertEqual(updater.state, .translocated)
        guard case .failed(new, .some, _) = notices.first else { return XCTFail("The click says nothing") }
        XCTAssertEqual(try version(), "0.9.0")
    }

    func testARefusedRestartKeepsTheUpdateForTheQuit() async throws {
        let (updater, _) = try makeUpdater()
        _ = try keep("0.10.0")
        updater.found(try release("0.10.0"), running: old)
        await updater.prepare()
        updater.confirmRestart = { false }
        await updater.restartAndUpdate()
        XCTAssertFalse(updater.isRestarting)
        XCTAssertEqual(updater.waiting?.version, new)
    }

    func testDaysCountFromTheFirstVersionAndEndWithAnUpdate() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(WaitingSince.date(for: old, in: defaults, now: start), start)
        XCTAssertEqual(WaitingSince.date(for: old, in: defaults, now: start + 86400 * 8), start)
        XCTAssertEqual(WaitingUpdate.days(since: start, now: start + 86400 * 7 - 1), 6)
        XCTAssertEqual(WaitingUpdate.days(since: start, now: start + 86400 * 7), 7)
        XCTAssertEqual(WaitingSince.date(for: new, in: defaults, now: start + 5), start + 5)
    }

    func testTheReminderComesBackTheNextDay() throws {
        let (updater, _) = try makeUpdater()
        updater.simulateWaiting(new, days: 6)
        XCTAssertFalse(updater.showsReminder)
        updater.simulateWaiting(new, days: 7)
        XCTAssertTrue(updater.showsReminder)
        updater.closeReminder()
        XCTAssertFalse(updater.showsReminder)
        updater.simulateWaiting(new, days: 8)
        XCTAssertTrue(updater.showsReminder)
    }

    private func makeUpdater() throws -> (Updater, UserDefaults) {
        var installer = UpdateInstaller(
            bundleURL: installed, bundleIdentifier: "test.app", teamID: "ABCDE12345", currentVersion: old
        )
        installer.keptFolder = folder.appending(path: "Kept")
        installer.requirement = "identifier \"test.app\"" // the test app has no Developer ID
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let client = GitHubReleaseClient(repository: "o/r")
        return (Updater(installer: installer, client: client, defaults: defaults), defaults)
    }

    private func keep(_ version: String) throws -> URL {
        try TestApp.make(folder.appending(path: "Kept/\(version)/Test.app"), version: version)
    }

    private func release(_ version: String) throws -> GitHubRelease {
        let page = try XCTUnwrap(URL(string: "https://github.com/o/r/releases/tag/\(version)"))
        return GitHubRelease(tagName: version, pageURL: page, notes: nil, assets: [])
    }

    private func version() throws -> String? {
        let info = NSDictionary(contentsOf: installed.appending(path: "Contents/Info.plist"))
        return info?["CFBundleShortVersionString"] as? String
    }
}
