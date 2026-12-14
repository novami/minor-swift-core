import Foundation
@testable import MinorUpdater
import XCTest

final class MinorUpdaterTests: XCTestCase {
    func testVersionParsingAndOrdering() throws {
        let version = try XCTUnwrap(SemanticVersion("1.10.0"))
        XCTAssertEqual(version.description, "1.10.0")
        XCTAssertGreaterThan(version, try XCTUnwrap(SemanticVersion("1.9.12")))

        for invalid in ["v1.0.0", "1.0", "1.0.0-beta", "01.0.0", "1.0.0.1", "1..0", ""] {
            XCTAssertNil(SemanticVersion(invalid), invalid)
        }
    }

    func testReleaseDecoding() throws {
        let json = """
            {"tag_name": "1.2.3", "html_url": "https://github.com/o/r/releases/tag/1.2.3", "body": "Notes",
             "assets": [{"name": "App-1.2.3.zip", "size": 10, "digest": "sha256:ab",
                         "browser_download_url": "https://github.com/o/r/releases/download/1.2.3/App-1.2.3.zip"}]}
            """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertEqual(release.version, SemanticVersion(major: 1, minor: 2, patch: 3))
        XCTAssertEqual(release.assets.first?.digest, "sha256:ab")
    }

    func testDownloadOnlyFromTheRepositoryReleasesOnGitHub() throws {
        func asset(_ url: String) throws -> GitHubReleaseAsset {
            let json = #"{"name": "A.zip", "size": 1, "browser_download_url": "\#(url)"}"#
            return try JSONDecoder().decode(GitHubReleaseAsset.self, from: Data(json.utf8))
        }
        let good = "https://github.com/novami/app/releases/download/1.0.0/A.zip"
        XCTAssertTrue(try asset(good).isDownloadable(from: "novami/app"))
        XCTAssertTrue(try asset(good).isDownloadable(from: "Novami/App"))
        XCTAssertFalse(try asset(good).isDownloadable(from: "novami/other"))
        XCTAssertFalse(try asset(good.replacing("https", with: "http")).isDownloadable(from: "novami/app"))
        let foreign = try asset("https://evil.example/novami/app/releases/download/1.0.0/A.zip")
        XCTAssertFalse(foreign.isDownloadable(from: "novami/app"))
        XCTAssertFalse(try asset("https://github.com/novami/app/archive/1.0.0.zip").isDownloadable(from: "novami/app"))
    }

    func testTranslocationDetection() {
        XCTAssertTrue(UpdateInstaller.isTranslocated("/private/var/folders/x/T/AppTranslocation/ABC/d/App.app"))
        XCTAssertFalse(UpdateInstaller.isTranslocated("/Applications/App.app"))
    }

    @MainActor
    func testAutomaticInstallIsOnByDefaultAndStored() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let updater = Updater(defaults: defaults)
        XCTAssertTrue(updater.automaticInstall)
        updater.automaticInstall = false
        XCTAssertFalse(Updater(defaults: defaults).automaticInstall)
    }

    @MainActor
    func testOneSwitchSetsBothAutomaticOptions() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let updater = Updater(defaults: defaults)
        XCTAssertTrue(updater.automaticUpdates)
        updater.automaticUpdates = false
        XCTAssertFalse(updater.automaticChecks)
        XCTAssertFalse(updater.automaticInstall)
        XCTAssertNil(Updater(defaults: defaults).lastCheck)
    }

    func testPendingUpdateIsJudgedByTheRunningVersionOnce() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let old = SemanticVersion(major: 1, minor: 0, patch: 0)
        let new = SemanticVersion(major: 1, minor: 1, patch: 0)
        let page = try XCTUnwrap(URL(string: "https://github.com/o/r/releases/tag/1.1.0"))
        PendingUpdate(from: old, to: new, page: page).save(to: defaults)
        XCTAssertEqual(
            PendingUpdate.takeNotice(from: defaults, running: new), .installed(from: old, to: new, page: page)
        )
        XCTAssertNil(PendingUpdate.takeNotice(from: defaults, running: new))

        PendingUpdate(from: old, to: new).save(to: defaults)
        XCTAssertEqual(PendingUpdate.takeNotice(from: defaults, running: old), .failed(new, reason: nil, page: nil))
    }

    @MainActor
    func testFailureOfOneVersionIsReportedOnce() throws {
        let updater = Updater(defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        var notices: [UpdateNotice] = []
        updater.onNotice = { notices.append($0) }
        let failed = UpdateNotice.failed(SemanticVersion(major: 1, minor: 1, patch: 0), reason: "x", page: nil)
        updater.report(failed)
        updater.report(failed)
        XCTAssertEqual(notices, [failed])
    }

    func testSHA256() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("abc".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(
            try UpdateInstaller.sha256(of: url),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }
}

final class QuarantineTests: XCTestCase {
    func testRemovesQuarantineFromBundleAndItsFiles() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "q-\(UUID().uuidString).app")
        let file = app.appending(path: "Contents/file")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: app) }
        let value = Array("0083;00000000;Safari;".utf8)
        for path in [app.path, file.path] {
            XCTAssertEqual(setxattr(path, "com.apple.quarantine", value, value.count, 0, 0), 0)
        }
        try UpdateInstaller.removeQuarantine(at: app)
        XCTAssertEqual(getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0), -1)
        XCTAssertEqual(getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0), -1)
        // Nothing left to remove is no error.
        try UpdateInstaller.removeQuarantine(at: app)
    }

    func testRecognisesTranslocatedPath() {
        XCTAssertTrue(UpdateInstaller.isTranslocated("/private/var/folders/x/AppTranslocation/ABC/d/App.app"))
        XCTAssertFalse(UpdateInstaller.isTranslocated("/Applications/App.app"))
    }
}

@MainActor
final class CheckFailureTests: XCTestCase {
    func testFailureAndAttemptTimeSurviveARestart() throws {
        let name = "failure-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let attempt = Date(timeIntervalSince1970: 2_000_000_000)
        defaults.set(Date(timeIntervalSince1970: 1_000_000_000), forKey: "MinorUpdater.lastCheck")
        defaults.set(attempt, forKey: "MinorUpdater.lastAttempt")
        defaults.set("offline", forKey: "MinorUpdater.lastFailure")
        let updater = Updater(defaults: defaults)
        XCTAssertEqual(updater.lastCheck, attempt)
        XCTAssertEqual(updater.lastCheckFailure, "offline")
    }
}
