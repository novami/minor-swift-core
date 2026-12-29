import AppKit

/// A button in the accent color. The system draws its own ones gray in a window without the keyboard,
/// also the default one and one with a `bezelColor`.
final class NoticeButton: NSButton {
    private var isMain = false

    convenience init(_ title: String, isMain: Bool, target: AnyObject, action: Selector) {
        self.init(title: title, target: target, action: action)
        self.isMain = isMain
        isBordered = false
        if isMain { keyEquivalent = "\r" }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(72, ceil(label.size().width) + 32), height: 28)
    }

    private var shape: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7) }

    private var label: NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium),
            .foregroundColor: isMain ? NSColor.alternateSelectedControlTextColor : tintedText,
        ])
    }

    /// The accent color alone is hard to read on its own light shade.
    private var tintedText: NSColor {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor.controlAccentColor.blended(withFraction: 0.35, of: isDark ? .white : .black) ?? .labelColor
    }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor.controlAccentColor
        (isMain ? color : color.withAlphaComponent(0.15)).setFill()
        shape.fill()
        if isHighlighted {
            NSColor.labelColor.withAlphaComponent(0.15).setFill()
            shape.fill()
        }
        let text = label, size = text.size()
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { shape.fill() }
}
