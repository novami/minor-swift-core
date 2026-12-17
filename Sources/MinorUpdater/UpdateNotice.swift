import AppKit

/// What happened with an update, to be told to the user once.
public enum UpdateNotice: Equatable, Sendable {
    /// The app restarted into a newer version.
    case installed(from: SemanticVersion, to: SemanticVersion, page: URL?)
    /// An automatic install failed. `reason` is nil when the app restarted and the old version still runs.
    case failed(SemanticVersion, reason: String?, page: URL?)

    public var page: URL? {
        switch self {
        case .installed(_, _, let page), .failed(_, _, let page): page
        }
    }
}

/// Texts of the notice window, localized by the app.
public struct UpdateNoticeLabels: Sendable {
    public var installedTitle: String
    /// Gets the previous and the new version.
    public var installedText: @Sendable (String, String) -> String
    public var failedTitle: String
    /// Gets the version that was not installed and the reason, when known.
    public var failedText: @Sendable (String, String?) -> String
    public var ok: String
    public var whatsNew: String
    public var releasePage: String
    /// What is new in the installed version, one item per line. Shown as a list in a wider window.
    public var installedNotes: String

    public init(
        installedTitle: String, installedText: @escaping @Sendable (String, String) -> String,
        failedTitle: String, failedText: @escaping @Sendable (String, String?) -> String,
        ok: String = "OK", whatsNew: String, releasePage: String, installedNotes: String = ""
    ) {
        self.installedTitle = installedTitle
        self.installedText = installedText
        self.failedTitle = failedTitle
        self.failedText = failedText
        self.ok = ok
        self.whatsNew = whatsNew
        self.releasePage = releasePage
        self.installedNotes = installedNotes
    }
}

/// The relaunch in progress, written before the app quits and read by the next launch.
struct PendingUpdate {
    static let key = "MinorUpdater.pendingUpdate"

    var from: SemanticVersion
    var to: SemanticVersion
    var page: URL?

    func save(to defaults: UserDefaults) {
        var values = ["from": from.description, "to": to.description]
        values["page"] = page?.absoluteString
        defaults.set(values, forKey: Self.key)
    }

    /// Reads and removes the record, and judges it by the version that runs now.
    static func takeNotice(from defaults: UserDefaults, running: SemanticVersion) -> UpdateNotice? {
        let values = defaults.dictionary(forKey: key) as? [String: String]
        defaults.removeObject(forKey: key)
        guard let values, let from = values["from"].flatMap(SemanticVersion.init),
              let to = values["to"].flatMap(SemanticVersion.init)
        else { return nil }
        let page = values["page"].flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        if running >= to { return .installed(from: from, to: running, page: page) }
        return .failed(to, reason: nil, page: page)
    }
}

extension Updater {
    /// Shows a notice as a sheet of the front window, or as its own alert when no window is open.
    /// Call before `startAutomaticChecks()`.
    public func presentNotices(labels: UpdateNoticeLabels) {
        onNotice = { notice in
            // Later, so a launch can finish and open its windows first. Not a task: a modal alert inside one
            // would hold up every other task of the main actor.
            RunLoop.main.perform { MainActor.assumeIsolated { Self.present(notice, labels: labels) } }
        }
    }

    static func alert(for notice: UpdateNotice, labels: UpdateNoticeLabels) -> NSAlert {
        let alert = NSAlert()
        let pageButton: String
        switch notice {
        case .installed(let from, let to, _):
            alert.messageText = labels.installedTitle
            alert.informativeText = labels.installedText(from.description, to.description)
            alert.accessoryView = notesList(labels.installedNotes)
            pageButton = labels.whatsNew
        case .failed(let version, let reason, _):
            alert.alertStyle = .warning
            alert.messageText = labels.failedTitle
            alert.informativeText = labels.failedText(version.description, reason)
            pageButton = labels.releasePage
        }
        alert.addButton(withTitle: labels.ok)
        if notice.page != nil { alert.addButton(withTitle: pageButton) }
        return alert
    }

    /// A bulleted, left aligned list, about twice as wide as the text of a plain alert. Its width widens the alert.
    private static func notesList(_ notes: String) -> NSView? {
        let lines = notes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let width: CGFloat = 480
        let indent: CGFloat = 14
        let style = NSMutableParagraphStyle()
        style.headIndent = indent
        style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
        style.paragraphSpacing = 8
        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = NSAttributedString(
            string: lines.map { "•\t\($0)" }.joined(separator: "\n"),
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style,
            ]
        )
        label.preferredMaxLayoutWidth = width
        let height = label.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height
        label.frame = NSRect(x: 0, y: 0, width: width, height: height)
        return label
    }

    private static func present(_ notice: UpdateNotice, labels: UpdateNoticeLabels) {
        let alert = alert(for: notice, labels: labels)
        let open = { (response: NSApplication.ModalResponse) in
            if response == .alertSecondButtonReturn, let page = notice.page { NSWorkspace.shared.open(page) }
        }
        NSApp.activate()
        let window = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }.first { $0.isVisible && $0.canBecomeMain }
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { open(response) } }
        } else {
            open(alert.runModal())
        }
    }
}
