import SwiftUI

/// The same "Updates" section for the settings of every Minor app: a switch, the current version,
/// the last check and a button on the right. Put it at the bottom of the General tab, inside a grouped `Form`.
public struct UpdatesSection: View {
    public struct Labels: Sendable {
        public var title: String
        public var automatic: String
        public var currentVersion: String
        public var lastCheck: String
        public var never: String
        public var checkNow: String
        /// Shown when a found update waits because the app cannot restart now.
        public var postponed: String
        /// Maps the English reason of an unavailable updater to the app's language.
        public var reason: @Sendable (String) -> String

        public init(
            title: String = "Updates",
            automatic: String = "Automatic updates",
            currentVersion: String = "Current version",
            lastCheck: String = "Last check",
            never: String = "Never",
            checkNow: String = "Check and update now",
            postponed: String = "The update will be installed as soon as the app can restart.",
            reason: @escaping @Sendable (String) -> String = { $0 }
        ) {
            self.title = title
            self.automatic = automatic
            self.currentVersion = currentVersion
            self.lastCheck = lastCheck
            self.never = never
            self.checkNow = checkNow
            self.postponed = postponed
            self.reason = reason
        }
    }

    @Bindable private var updater: Updater
    private let labels: Labels

    public init(updater: Updater, labels: Labels = Labels()) {
        self.updater = updater
        self.labels = labels
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private var busy: Bool { updater.state == .checking || updater.state == .downloading }

    public var body: some View {
        Section(labels.title) {
            Toggle(labels.automatic, isOn: $updater.automaticUpdates)
                .disabled(!updater.isAvailable)
            LabeledContent(labels.currentVersion, value: version)
            LabeledContent(labels.lastCheck) {
                if busy {
                    ProgressView().controlSize(.small)
                } else if let date = updater.lastCheck {
                    Text(date, format: .dateTime.day().month().year().hour().minute())
                } else {
                    Text(labels.never)
                }
            }
            switch updater.state {
            case .unavailable(let reason): Text(labels.reason(reason)).font(.callout).foregroundStyle(.secondary)
            case .failed(let message): Text(message).font(.callout).foregroundStyle(.red)
            case .available where !updater.canInstallNow():
                Text(labels.postponed).font(.callout).foregroundStyle(.secondary)
            default: EmptyView()
            }
            HStack {
                Spacer()
                Button(labels.checkNow) { Task { await updater.checkAndInstall() } }
                    .disabled(!updater.isAvailable || busy)
            }
        }
    }
}
