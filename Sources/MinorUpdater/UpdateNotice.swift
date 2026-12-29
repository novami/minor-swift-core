import Foundation

/// What happened with an update, to be told to the user once.
public enum UpdateNotice: Equatable, Sendable {
    /// The app runs in a newer version for the first time.
    case installed(from: SemanticVersion, to: SemanticVersion, page: URL?)
    /// An update failed. `reason` is nil when it is not known why the old version still runs.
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
    /// What is new in the installed version, one item per line. Shown as a list.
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

/// The install in progress, written before the app quits and read by the next launch.
struct PendingUpdate {
    static let key = "MinorUpdater.pendingUpdate"

    var from: SemanticVersion
    var to: SemanticVersion
    var page: URL?
    /// Why the install failed.
    var reason: String?

    func save(to defaults: UserDefaults) {
        var values = ["from": from.description, "to": to.description]
        values["page"] = page?.absoluteString
        values["reason"] = reason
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
        return .failed(to, reason: values["reason"], page: page)
    }
}

extension Updater {
    /// Shows a notice in a window of its own, once the app has opened its windows. The app does not wait for it.
    /// Call before `startAutomaticChecks()`.
    public func presentNotices(labels: UpdateNoticeLabels) {
        onNotice = { UpdateNoticePanel.show($0, labels: labels) }
    }
}
