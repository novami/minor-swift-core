import XCTest

/// A small signed app `test.app`.
enum TestApp {
    static func make(_ app: URL, version: String) throws -> URL {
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

    static func run(_ path: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
