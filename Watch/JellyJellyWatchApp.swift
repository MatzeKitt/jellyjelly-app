import SwiftUI
import WatchKit

@main
struct JellyJellyWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @State private var app = AppModel.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(app)
                .environment(\.palette, app.settings.theme.palette)
                .tint(app.settings.theme.palette.accent)
        }
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        MainActor.assumeIsolated {
            CompanionLink.shared.start()
            // Here rather than in a view, so downloads also continue when the system wakes the app in the background.
            Task {
                await AppModel.shared.restoreSession()
            }
        }
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let task = task as? WKURLSessionRefreshBackgroundTask, task.sessionIdentifier == DownloadManager.sessionIdentifier {
                MainActor.assumeIsolated {
                    AppModel.shared.downloads.handleBackgroundEvents {
                        task.setTaskCompletedWithSnapshot(false)
                    }
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
