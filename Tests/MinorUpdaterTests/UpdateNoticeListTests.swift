import AppKit
import XCTest
@testable import MinorUpdater

@MainActor
final class UpdateNoticeListTests: XCTestCase {
    func testNotesBecomeBulletsOnlyWhenGiven() {
        XCTAssertEqual(UpdateNoticePanel.notesList("First.\n\nSecond.")?.stringValue, "•\tFirst.\n•\tSecond.")
        XCTAssertNil(UpdateNoticePanel.notesList(""))
    }

    func testTheWindowHoldsUpNothing() throws {
        _ = NSApplication.shared
        let labels = UpdateNoticeLabels(
            installedTitle: "Updated", installedText: { "\($0) to \($1)" }, failedTitle: "", failedText: { _, _ in "" },
            whatsNew: "", releasePage: "", installedNotes: "First.\nSecond."
        )
        let version = SemanticVersion(major: 1, minor: 0, patch: 0)
        let panel = UpdateNoticePanel(.installed(from: version, to: version, page: nil), labels: labels)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertGreaterThan(panel.frame.height, 120)
        let view = try XCTUnwrap(panel.contentView)
        view.layoutSubtreeIfNeeded()
        // The button is under the list.
        let list = try XCTUnwrap(view.subviews.compactMap { $0 as? NSStackView }.first { $0.orientation == .vertical })
        for part in view.subviews {
            XCTAssertTrue(view.bounds.contains(part.frame))
            XCTAssertTrue(part === list || !part.frame.intersects(list.frame))
        }
    }
}
