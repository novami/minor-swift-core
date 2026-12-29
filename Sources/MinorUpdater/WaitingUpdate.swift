import Foundation

/// A newer version the app offers to the user.
public struct WaitingUpdate: Equatable, Sendable {
    /// After so many days the reminder gets more visible.
    public static let overdueDays = 7

    public let version: SemanticVersion
    /// What is new in it.
    public let page: URL?
    /// False when the app folder is read-only, the update then needs a click.
    public let installsOnQuit: Bool
    /// Whole days the running version has been out of date.
    public let days: Int

    public var isOverdue: Bool { days >= Self.overdueDays }

    static func days(since start: Date, now: Date = .now) -> Int {
        max(0, Int(now.timeIntervalSince(start) / 86400))
    }
}

/// Since when the running version has had an update. A newer one does not start the count again, with daily
/// releases the reminder would never come. The count belongs to the running version, so an update ends it.
enum WaitingSince {
    static let key = "MinorUpdater.waitingSince"

    static func date(for running: SemanticVersion, in defaults: UserDefaults, now: Date = .now) -> Date {
        let stored = defaults.dictionary(forKey: key)
        if stored?["version"] as? String == running.description, let date = stored?["date"] as? Date { return date }
        defaults.set(["version": running.description, "date": now], forKey: key)
        return now
    }

    static func clear(in defaults: UserDefaults) { defaults.removeObject(forKey: key) }
}
