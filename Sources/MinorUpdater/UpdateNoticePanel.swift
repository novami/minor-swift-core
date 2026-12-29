import AppKit

/// The notice in a window of its own. The app works on under it and the keyboard stays where it was.
@MainActor
final class UpdateNoticePanel: NSPanel {
    /// Kept until closed.
    private static var shown: UpdateNoticePanel?
    private static let textWidth: CGFloat = 480
    private var page: URL?

    /// Shows the notice in front of the windows the app opens at its launch.
    /// An app of the menu bar opens none, so it does not wait long.
    static func show(_ notice: UpdateNotice, labels: UpdateNoticeLabels) {
        Task {
            for _ in 0..<30 where !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let panel = UpdateNoticePanel(notice, labels: labels)
            shown?.close()
            shown = panel
            panel.place(over: NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain })
            panel.orderFrontRegardless()
        }
    }

    init(_ notice: UpdateNotice, labels: UpdateNoticeLabels) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        page = notice.page
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        // Clicking the text does not take the keyboard from the editor.
        becomesKeyOnlyIfNeeded = true
        let texts: [NSView]
        let pageButton: String
        switch notice {
        case .installed(let from, let to, _):
            title = labels.installedTitle
            let list = Self.notesList(labels.installedNotes)
            let text = labels.installedText(from.description, to.description)
            texts = Self.texts(title, text) + (list.map { [$0] } ?? [])
            pageButton = labels.whatsNew
        case .failed(let version, let reason, _):
            title = labels.failedTitle
            texts = Self.texts(title, labels.failedText(version.description, reason))
            pageButton = labels.releasePage
        }
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        contentView = content(texts, labels.ok, pageButton)
        setContentSize(contentView?.fittingSize ?? .zero)
    }

    private func content(_ texts: [NSView], _ okTitle: String, _ pageTitle: String) -> NSView {
        let okButton = NSButton(title: okTitle, target: self, action: #selector(dismiss))
        okButton.keyEquivalent = "\r"
        var buttons = [okButton]
        if page != nil { buttons.insert(NSButton(title: pageTitle, target: self, action: #selector(openPage)), at: 0) }
        let row = NSStackView(views: buttons)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.setAccessibilityElement(false)
        let column = NSStackView(views: texts)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        let view = NSView()
        for part in [icon, column, row] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 64), icon.heightAnchor.constraint(equalToConstant: 64),
            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            icon.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            column.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            column.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 16),
            column.widthAnchor.constraint(equalToConstant: Self.textWidth),
            view.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: 24),
            row.topAnchor.constraint(equalTo: column.bottomAnchor, constant: 20),
            row.topAnchor.constraint(greaterThanOrEqualTo: icon.bottomAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: 20),
        ])
        return view
    }

    /// In the middle of the window, or of the screen without one.
    private func place(over window: NSWindow?) {
        guard let window, let screen = (window.screen ?? .main)?.visibleFrame else { return center() }
        let right = max(screen.minX, screen.maxX - frame.width), top = max(screen.minY, screen.maxY - frame.height)
        let x = min(max(window.frame.midX - frame.width / 2, screen.minX), right)
        let y = min(max(window.frame.midY - frame.height / 2, screen.minY), top)
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    override func close() {
        super.close()
        if Self.shown === self { Self.shown = nil }
    }

    /// Esc
    override func cancelOperation(_ sender: Any?) { close() }

    @objc private func dismiss() { close() }

    @objc private func openPage() {
        if let page { NSWorkspace.shared.open(page) }
        close()
    }

    private static func texts(_ title: String, _ text: String) -> [NSView] {
        [label(title, .boldSystemFont(ofSize: 15)), label(text, .systemFont(ofSize: NSFont.systemFontSize))]
    }

    private static func label(_ text: String, _ font: NSFont, _ style: NSParagraphStyle = .default) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ])
        label.preferredMaxLayoutWidth = textWidth
        return label
    }

    /// A bulleted, left aligned list.
    static func notesList(_ notes: String) -> NSTextField? {
        let lines = notes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let indent: CGFloat = 14
        let style = NSMutableParagraphStyle()
        style.headIndent = indent
        style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
        style.paragraphSpacing = 8
        let text = lines.map { "•\t\($0)" }.joined(separator: "\n")
        return label(text, .systemFont(ofSize: NSFont.systemFontSize), style)
    }
}
