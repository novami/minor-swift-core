import SwiftUI

/// The same "Updates" section for the settings of every Minor app: a switch, the current version,
/// the last check and a button on the right. Put it at the bottom of the General tab, inside a grouped `Form`.
public struct UpdatesSection: View {
    public struct Labels: Sendable {
        public var title: String
        public var automatic: String
        public var currentVersion: String
        public var lastCheck: String
        /// Starts the line shown when the last check failed, followed by the reason.
        public var checkFailed: String
        public var never: String
        public var checkNow: String
        /// Shown when an update was found, gets the version.
        public var available: @Sendable (String) -> String
        /// Shown with it when the app folder is read-only for the user.
        public var readOnlyLocation: String
        /// Shown when the update is downloaded, gets the version.
        public var ready: @Sendable (String) -> String
        /// Shown while downloading, followed by the percentage.
        public var downloading: String
        public var installing: String
        /// Shown when the update is installed but the app did not quit by itself.
        public var restartNeeded: String
        /// Shown when the app runs from a temporary read-only copy and cannot update itself.
        public var translocated: String
        public var removeQuarantine: String
        /// Maps the English reason of an unavailable updater or of a failure (`UpdateError`) to the app's language.
        public var reason: @Sendable (String) -> String

        public init(
            title: String = "Updates",
            automatic: String = "Automatic updates",
            currentVersion: String = "Current version",
            lastCheck: String = "Last check",
            checkFailed: String = "The last check failed.",
            never: String = "Never",
            checkNow: String = "Check and update now",
            available: @escaping @Sendable (String) -> String = { "Version \($0) is available." },
            readOnlyLocation: String = "The app folder is read-only for you, so the update is installed into "
                + "~/Applications. Only if that fails, the administrator password is asked.",
            ready: @escaping @Sendable (String) -> String = {
                "Version \($0) is ready. It will be installed when you quit the app."
            },
            downloading: String = "Downloading the update…",
            installing: String = "Installing and restarting the app…",
            restartNeeded: String = "The update is installed. Quit the app to finish, it will reopen by itself.",
            translocated: String = "The app runs from a temporary read-only copy and cannot update itself. "
                + "Removing the quarantine mark of the app fixes it.",
            removeQuarantine: String = "Remove quarantine and restart",
            reason: @escaping @Sendable (String) -> String = { $0 }
        ) {
            self.title = title
            self.automatic = automatic
            self.currentVersion = currentVersion
            self.lastCheck = lastCheck
            self.checkFailed = checkFailed
            self.never = never
            self.checkNow = checkNow
            self.available = available
            self.readOnlyLocation = readOnlyLocation
            self.ready = ready
            self.downloading = downloading
            self.installing = installing
            self.restartNeeded = restartNeeded
            self.translocated = translocated
            self.removeQuarantine = removeQuarantine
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

    private var busy: Bool { updater.state.isBusy }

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
            if let failure = updater.lastCheckFailure, !updater.state.isFailed {
                Text("\(labels.checkFailed) \(labels.reason(failure))").font(.callout).foregroundStyle(.red)
            }
            switch updater.state {
            case .unavailable(let reason): Text(labels.reason(reason)).font(.callout).foregroundStyle(.secondary)
            case .failed(let message): Text(labels.reason(message)).font(.callout).foregroundStyle(.red)
            case .available(let version, _):
                VStack(alignment: .leading, spacing: 4) {
                    Text(labels.available(version.description)).font(.callout.weight(.medium))
                    if !updater.canInstallInPlace {
                        Text(labels.readOnlyLocation)
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            case .ready(let version):
                VStack(alignment: .leading, spacing: 4) {
                    let text = updater.canInstallInPlace ? labels.ready : labels.available
                    Text(text(version.description))
                    if !updater.canInstallInPlace { Text(labels.readOnlyLocation) }
                }
                .font(.callout).foregroundStyle(.secondary)
            case .downloading(let fraction):
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(labels.downloading)
                        Spacer()
                        if let fraction { Text(fraction, format: .percent.precision(.fractionLength(0))) }
                    }
                    if let fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
                }
                .font(.callout).foregroundStyle(.secondary)
            case .installing: Text(labels.installing).font(.callout).foregroundStyle(.secondary)
            case .restartNeeded: Text(labels.restartNeeded).font(.callout).foregroundStyle(.secondary)
            case .translocated: Text(labels.translocated).font(.callout).foregroundStyle(.secondary)
            default: EmptyView()
            }
            HStack {
                Spacer()
                if updater.state == .translocated {
                    Button(labels.removeQuarantine) { Task { await updater.removeQuarantineAndRestart() } }
                }
                Button(labels.checkNow) { Task { await updater.checkAndInstall() } }
                    .disabled(!updater.isAvailable || busy)
            }
        }
    }
}
