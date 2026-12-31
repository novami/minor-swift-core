import AppKit

/// The tabs of a settings window, all in one frame in the toolbar. The system would draw a frame around each of them.
/// Use it as `contentViewController` of a window with `toolbarStyle = .preference`. The window title follows the tab.
open class MinorTabs: NSTabViewController {
    private static let stripItem = NSToolbarItem.Identifier("minor.tabs")
    /// The buttons in the toolbar.
    public let strip = MinorTabStrip()

    override public init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nibName, bundle: bundle)
        tabStyle = .toolbar
        strip.onSelect = { [weak self] in self?.selectedTabViewItemIndex = $0 }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    /// Shows the current labels and pictures. Call it after changing them, for example with the language.
    public func updateTabs() {
        strip.show(tabViewItems.map { ($0.label, $0.image) }, selected: selectedTabViewItemIndex)
        if tabViewItems.indices.contains(selectedTabViewItemIndex) {
            title = tabViewItems[selectedTabViewItemIndex].label
        }
    }

    override open func viewWillAppear() {
        super.viewWillAppear()
        updateTabs()
    }

    override open func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        updateTabs()
    }

    // The toolbar has a single item with all the tabs.

    override open func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.stripItem]
    }

    override open func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.stripItem]
    }

    override open func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }

    override open func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar: Bool
    ) -> NSToolbarItem? {
        guard identifier == Self.stripItem else { return nil }
        toolbar.displayMode = .iconOnly // the names are in the buttons
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.view = strip
        item.isBordered = false // the strip draws its frame itself
        updateTabs()
        return item
    }
}

/// Buttons with a picture above a name in one frame, one of them selected.
public final class MinorTabStrip: NSStackView {
    var onSelect: (Int) -> Void = { _ in }
    private(set) var buttons: [MinorTabButton] = []

    init() {
        super.init(frame: .zero)
        spacing = 2
        edgeInsets = NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ tabs: [(label: String, image: NSImage?)], selected: Int) {
        if buttons.count != tabs.count {
            buttons.forEach { $0.removeFromSuperview() }
            buttons = tabs.indices.map { index in
                let button = MinorTabButton()
                button.tag = index
                button.target = self
                button.action = #selector(choose)
                addArrangedSubview(button)
                return button
            }
            setAccessibilityChildren(buttons)
        }
        for (button, tab) in zip(buttons, tabs) {
            button.show(tab.label, tab.image, selected: button.tag == selected)
        }
    }

    @objc private func choose(_ sender: NSButton) { onSelect(sender.tag) }

    /// The arrow keys go through the tabs when keyboard navigation is on.
    fileprivate func move(from index: Int, by step: Int) {
        guard buttons.indices.contains(index + step) else { return }
        window?.makeFirstResponder(buttons[index + step])
        onSelect(index + step)
    }

    override public func draw(_ dirtyRect: NSRect) {
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.labelColor.withAlphaComponent(0.03).setFill()
        frame.fill()
        let needsContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        NSColor.labelColor.withAlphaComponent(needsContrast ? 0.6 : 0.14).setStroke()
        frame.stroke()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            center.removeObserver(self, name: name, object: nil)
            if let window { center.addObserver(self, selector: #selector(redraw), name: name, object: window) }
        }
    }

    /// The selected tab has the accent color only in the window with the keyboard.
    @objc private func redraw() { buttons.forEach { $0.needsDisplay = true } }
}

/// One tab. It draws itself, NSButton gives it the keyboard and accessibility.
final class MinorTabButton: NSButton {
    /// With the frame around it as much as the toolbar has room for.
    private static let height: CGFloat = 38
    private static let font = NSFont.systemFont(ofSize: 11)
    private var picture: NSImage?
    private(set) var isSelected = false

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        setAccessibilityRole(.radioButton)
        setAccessibilitySubrole(.tabButtonSubrole)
        setAccessibilityChildren([]) // not the cell as another button inside
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ label: String, _ image: NSImage?, selected: Bool) {
        title = label
        picture = image
        isSelected = selected
        setAccessibilityLabel(label)
        setAccessibilityValue(selected)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: Self.font]).width
        return NSSize(width: max(56, text.rounded(.up) + 18), height: Self.height)
    }

    /// The accent color, lighter in the dark appearance, where text in it would be hard to read.
    static func tint(selected: Bool, isKey: Bool, dark: Bool) -> NSColor {
        guard selected else { return .secondaryLabelColor }
        guard isKey else { return .labelColor }
        let accent = NSColor.controlAccentColor
        return dark ? accent.blended(withFraction: 0.35, of: .white) ?? accent : accent
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected || isHighlighted {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.12 : 0.07).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = Self.tint(selected: isSelected, isKey: window?.isKeyWindow ?? false, dark: dark)
        // A symbol applies the opacity of its color twice, so it gets a solid one and is drawn with the opacity.
        let shade = color.usingColorSpace(.deviceRGB) ?? color
        let symbol = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            .applying(.init(paletteColors: [shade.withAlphaComponent(1)]))
        if let picture = picture?.withSymbolConfiguration(symbol) {
            let size = picture.size
            let middle: CGFloat = 12
            let origin = NSPoint(x: bounds.midX - size.width / 2, y: middle - size.height / 2)
            picture.draw(
                in: NSRect(origin: origin, size: size), from: .zero, operation: .sourceOver,
                fraction: shade.alphaComponent, respectFlipped: true, hints: nil
            )
        }
        let text = NSAttributedString(string: title, attributes: [.font: Self.font, .foregroundColor: color])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.height - size.height - 1))
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill() }

    /// Follows the mouse until it is let go. A tab is chosen only when that is above it.
    override func mouseDown(with event: NSEvent) {
        isHighlighted = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let isInside = bounds.contains(convert(next.locationInWindow, from: nil))
            isHighlighted = isInside && next.type != .leftMouseUp
            guard next.type == .leftMouseUp else { continue }
            if isInside { sendAction(action, to: target) }
            return
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow: (superview as? MinorTabStrip)?.move(from: tag, by: -1)
        case .rightArrow: (superview as? MinorTabStrip)?.move(from: tag, by: 1)
        default: super.keyDown(with: event)
        }
    }
}
