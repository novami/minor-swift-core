import XCTest
@testable import MinorUpdater

final class DownloadGuardTests: XCTestCase {
    func testRedirectsStayOnGitHubOverHTTPS() {
        let trusted = ["https://github.com/a/b/releases/download/1/x.zip",
                       "https://objects.githubusercontent.com/x", "https://release-assets.githubusercontent.com/x"]
        for url in trusted { XCTAssertTrue(DownloadGuard.isTrusted(URL(string: url)), url) }
        let refused = ["http://github.com/x", "https://evilgithub.com/x", "https://github.com.evil.example/x",
                       "https://githubusercontent.com.evil.example/x", "file:///etc/passwd"]
        for url in refused { XCTAssertFalse(DownloadGuard.isTrusted(URL(string: url)), url) }
    }
}
