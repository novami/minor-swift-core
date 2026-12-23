import XCTest
@testable import MinorUpdater

@MainActor
final class QuitTests: XCTestCase {
    /// AppKit waits for a `.terminateLater` reply the same way: in a nested run loop started by the quit.
    func testMainActorTasksRunWhileTheQuitWaits() async {
        let quit = expectation(description: "quit")
        var replied = false
        quitFromRunLoop {
            Task { @MainActor in replied = true }
            let deadline = Date.now + 2
            while !replied, Date.now < deadline { RunLoop.main.run(mode: .default, before: .now + 0.05) }
            quit.fulfill()
        }
        await fulfillment(of: [quit], timeout: 5)
        XCTAssertTrue(replied)
    }
}
