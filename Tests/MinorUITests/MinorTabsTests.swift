import AppKit
import XCTest
@testable import MinorUI

@MainActor
final class MinorTabsTests: XCTestCase {
    func testAllTabsAreInOneToolbarItem() throws {
        let tabs = MinorTabs()
        for name in ["General", "Tools", "Updates"] {
            let page = NSViewController()
            page.view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
            let item = NSTabViewItem(viewController: page)
            item.label = name
            item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        tabs.updateTabs()

        XCTAssertEqual(window.toolbar?.items.count, 1)
        XCTAssertTrue(window.toolbar?.items.first?.view === tabs.strip)
        XCTAssertEqual(tabs.strip.buttons.map(\.title), ["General", "Tools", "Updates"])

        tabs.strip.buttons[1].performClick(nil)
        XCTAssertEqual(tabs.selectedTabViewItemIndex, 1)
        XCTAssertEqual(tabs.strip.buttons.map(\.isSelected), [false, true, false])
        XCTAssertEqual(window.title, "Tools")

        // The arrow keys stop at the last one.
        for _ in 0..<2 { tabs.strip.buttons[tabs.selectedTabViewItemIndex].keyDown(with: try arrow(.rightArrow)) }
        XCTAssertEqual(tabs.selectedTabViewItemIndex, 2)
        tabs.strip.buttons[2].keyDown(with: try arrow(.leftArrow))
        XCTAssertEqual(tabs.selectedTabViewItemIndex, 1)

        // The language changed.
        tabs.tabViewItems[1].label = "Nástroje"
        tabs.updateTabs()
        XCTAssertEqual(window.title, "Nástroje")
        XCTAssertEqual(tabs.strip.buttons[1].accessibilityLabel(), "Nástroje")
    }

    private func arrow(_ key: NSEvent.SpecialKey) throws -> NSEvent {
        let text = String(key.unicodeScalar)
        return try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false,
            keyCode: key == .leftArrow ? 123 : 124
        ))
    }
}
