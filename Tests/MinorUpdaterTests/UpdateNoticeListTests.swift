import AppKit
import XCTest
@testable import MinorUpdater

@MainActor
final class UpdateNoticeListTests: XCTestCase {
    func testNotesBecomeBulletsOnlyWhenGiven() {
        XCTAssertEqual(list("First.\n\nSecond.")?.stringValue, "•\tFirst.\n•\tSecond.")
        XCTAssertNil(list(""))
    }

    private func list(_ notes: String) -> NSTextField? {
        let labels = UpdateNoticeLabels(
            installedTitle: "", installedText: { _, _ in "" }, failedTitle: "", failedText: { _, _ in "" },
            whatsNew: "", releasePage: "", installedNotes: notes
        )
        let version = SemanticVersion(major: 1, minor: 0, patch: 0)
        let notice = UpdateNotice.installed(from: version, to: version, page: nil)
        return Updater.alert(for: notice, labels: labels).accessoryView as? NSTextField
    }
}
