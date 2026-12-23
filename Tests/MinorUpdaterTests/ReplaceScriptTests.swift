import Security
import XCTest

@testable import MinorUpdater

/// The script normally runs as root, everything but the ownership can be tried without it.
final class ReplaceScriptTests: XCTestCase {
    private var folder = URL(filePath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "replace it's \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testReplacesOnlyWithANewerIntactApp() throws {
        let installed = try makeApp("Installed", version: "0.9.0")
        let newer = try makeApp("Newer", version: "0.10.0")
        let requirement = "identifier \"test.app\" and info[CFBundleShortVersionString] > \"0.9.0\""

        XCTAssertNotEqual(try replace(installed, with: makeApp("Older", version: "0.8.0"), requirement), 0)
        let changed = try makeApp("Changed", version: "0.10.0")
        try Data("other".utf8).write(to: changed.appending(path: "Contents/Resources/file"))
        XCTAssertNotEqual(try replace(installed, with: changed, requirement), 0)
        let link = folder.appending(path: "Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: newer)
        XCTAssertNotEqual(try replace(installed, with: link, requirement), 0)
        XCTAssertEqual(try version(of: installed), "0.9.0")

        XCTAssertEqual(try replace(installed, with: newer, requirement), 0)
        XCTAssertEqual(try version(of: installed), "0.10.0")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(names.contains { $0.hasPrefix("Installed.app.") }, "The working folder stays behind")
    }

    func testTheRealRequirementRefusesAnAdHocApp() throws {
        let installed = try makeApp("Installed", version: "0.9.0")
        let installer = UpdateInstaller(
            bundleURL: installed, bundleIdentifier: "test.app", teamID: "ABCDE12345",
            currentVersion: try XCTUnwrap(SemanticVersion("0.9.0"))
        )
        var parsed: SecRequirement?
        XCTAssertEqual(
            SecRequirementCreateWithString(installer.replaceRequirement as CFString, [], &parsed), errSecSuccess
        )
        let newer = try makeApp("Newer", version: "0.10.0")
        XCTAssertNotEqual(try replace(installed, with: newer, installer.replaceRequirement), 0)
        XCTAssertEqual(try version(of: installed), "0.9.0")
    }

    private func makeApp(_ name: String, version: String) throws -> URL {
        let app = folder.appending(path: "\(name).app")
        let contents = app.appending(path: "Contents")
        let manager = FileManager.default
        for path in ["MacOS", "Resources"] {
            try manager.createDirectory(at: contents.appending(path: path), withIntermediateDirectories: true)
        }
        try manager.copyItem(at: URL(filePath: "/usr/bin/true"), to: contents.appending(path: "MacOS/app"))
        try Data("file".utf8).write(to: contents.appending(path: "Resources/file"))
        let info = [
            "CFBundleIdentifier": "test.app", "CFBundleExecutable": "app", "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version
        ]
        try PropertyListEncoder().encode(info).write(to: contents.appending(path: "Info.plist"))
        XCTAssertEqual(try run("/usr/bin/codesign", ["--force", "--sign", "-", app.path]), 0)
        return app
    }

    private func version(of app: URL) throws -> String? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    private func replace(_ app: URL, with new: URL, _ requirement: String) throws -> Int32 {
        try run("/bin/sh", ["-c", UpdateInstaller.replaceScript, "install", app.path, new.path, requirement])
    }

    private func run(_ path: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
