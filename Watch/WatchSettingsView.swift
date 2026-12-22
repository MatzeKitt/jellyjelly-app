import SwiftUI

struct WatchSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmsSignOut = false
    @State private var confirmsRemovingDownloads = false

    private static let skipIntervals: [Double] = [10, 15, 30, 45, 60]

    var body: some View {
        @Bindable var settings = app.settings
        List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.user?.name ?? "")
                        .font(.headline)
                    Text(app.serverName ?? app.client?.serverURL.host() ?? "")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("Streaming quality", selection: $settings.musicQuality) {
                    ForEach(MusicQuality.allCases) { quality in
                        Text(quality.title).tag(quality)
                    }
                }
            } header: {
                Text("Music")
            } footer: {
                Text("Downloads always keep the original file.")
            }
            Section("Audiobooks") {
                Picker("Skip back", selection: $settings.audiobookSkipBack) {
                    ForEach(Self.skipIntervals, id: \.self) { seconds in
                        Text("\(Int(seconds)) Seconds").tag(seconds)
                    }
                }
                Picker("Skip forward", selection: $settings.audiobookSkipForward) {
                    ForEach(Self.skipIntervals, id: \.self) { seconds in
                        Text("\(Int(seconds)) Seconds").tag(seconds)
                    }
                }
            }
            Section {
                Picker("Color Scheme", selection: $settings.theme) {
                    ForEach(ThemeScheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
            }
            Section {
                Toggle("Sync settings with iCloud", isOn: $settings.syncsWithICloud)
            } footer: {
                Text("Syncs the color scheme. Settings for playback stay separate on each device.")
            }
            Section {
                Button("Remove All Downloads", role: .destructive) {
                    confirmsRemovingDownloads = true
                }
                .disabled(app.downloads.records.isEmpty)
                Button("Sign Out", role: .destructive) {
                    confirmsSignOut = true
                }
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Remove all downloads from this Apple Watch?", isPresented: $confirmsRemovingDownloads) {
            Button("Remove All Downloads", role: .destructive) {
                app.downloads.removeAll()
            }
        }
        .confirmationDialog("Sign out?", isPresented: $confirmsSignOut) {
            Button("Sign Out", role: .destructive) {
                Task {
                    await app.signOut()
                }
            }
        } message: {
            Text("Downloads stay on this Apple Watch for when you sign in again.")
        }
    }
}
