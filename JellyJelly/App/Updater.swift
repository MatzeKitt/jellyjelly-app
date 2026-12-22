import Foundation
import Observation
import Sparkle

/// Sparkle's updater, observable so the menu and settings follow its state.
/// The feed and public key are set in Info.plist (`SUFeedURL`, `SUPublicEDKey`).
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// False while a check or an update is already in progress.
    private(set) var canCheckForUpdates = false

    var automaticallyChecksForUpdates: Bool {
        didSet {
            controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
            SettingsSync.shared.push("automaticallyChecksForUpdates")
        }
    }

    var automaticallyDownloadsUpdates: Bool {
        didSet {
            controller.updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
            SettingsSync.shared.push("automaticallyDownloadsUpdates")
        }
    }

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private init() {
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = controller.updater.automaticallyDownloadsUpdates
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated {
                self?.canCheckForUpdates = updater.canCheckForUpdates
            }
        }
        // Sparkle keeps them in the app's defaults, under its own keys.
        SettingsSync.shared.register([
            .init("automaticallyChecksForUpdates", localKey: "SUEnableAutomaticChecks", of: self, \.automaticallyChecksForUpdates),
            .init("automaticallyDownloadsUpdates", localKey: "SUAutomaticallyUpdate", of: self, \.automaticallyDownloadsUpdates),
        ])
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
