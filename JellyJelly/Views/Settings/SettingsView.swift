import SwiftUI

struct SettingsView: View {
    /// Embedded in the main window (JellyGoose style) or shown in the Settings window.
    var embedded: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @AppStorage(CrashReporter.enabledKey) private var sendsCrashReports = true
    @State private var confirmingRemoveAll = false

    var body: some View {
        @Bindable var settings = app.settings
        #if os(macOS)
        @Bindable var updater = Updater.shared
        #endif
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if embedded {
                    PageTitle(title: String(localized: "Settings"))
                        .padding(.horizontal, -Metrics.pagePadding)
                }

                SettingsGroup(title: "Appearance", systemImage: "paintpalette.fill") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.compact(150, phone: 130)), spacing: 14)], spacing: 14) {
                        ForEach(ThemeScheme.allCases) { scheme in
                            ThemeSwatch(scheme: scheme, selected: settings.theme == scheme) {
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    settings.theme = scheme
                                }
                            }
                        }
                    }
                    // The TV takes the language from its own settings, for every app at once.
                    #if os(macOS)
                    Divider().overlay(palette.hairline)
                    SettingsRow("Language", detail: settings.languageNeedsRestart ? "JellyJelly needs to restart to switch the language." : nil) {
                        HStack(spacing: 10) {
                            if settings.languageNeedsRestart {
                                Button("Restart Now", action: relaunch)
                            }
                            SettingsPicker(selection: $settings.language, options: Array(AppLanguage.allCases)) { $0.title }
                        }
                    }
                    #elseif os(iOS)
                    Divider().overlay(palette.hairline)
                    SettingsRow("Language", detail: "Choose the language of JellyJelly in the Settings app.") {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                    #endif
                }

                SettingsGroup(title: "YouTube", systemImage: "play.rectangle.fill") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Libraries containing YouTube channels")
                            .font(.system(size: 13, weight: .semibold))
                        Text(settings.youTubeLibraryIds.isEmpty
                             ? "Auto-detected by name (any library with “YouTube” in its name). Pick libraries to override."
                             : "Only the selected libraries are treated as YouTube channels.")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                        ForEach(app.libraries.filter { $0.collectionType == "tvshows" || $0.collectionType == nil || $0.collectionType == "homevideos" }) { library in
                            Toggle(library.displayName, isOn: Binding(
                                get: { app.isYouTubeLibrary(library.id) },
                                set: { on in
                                    var ids = settings.youTubeLibraryIds.isEmpty ? app.youTubeLibraries.map(\.id) : settings.youTubeLibraryIds
                                    if on {
                                        ids.append(library.id)
                                    } else {
                                        ids.removeAll { $0 == library.id }
                                    }
                                    settings.youTubeLibraryIds = Array(Set(ids))
                                    app.refresh()
                                }
                            ))
                            #if os(macOS)
                            .toggleStyle(.checkbox)
                            #elseif os(tvOS)
                            .toggleStyle(.appSwitch)
                            #else
                            .tint(palette.accent)
                            #endif
                        }
                    }
                    Divider().overlay(palette.hairline)
                    SettingsRow("Feed order") {
                        SettingsPicker(selection: $settings.feedOrder, options: Array(FeedOrder.allCases)) { $0.title }
                    }
                    SettingsRow("Show oldest first") {
                        Toggle("", isOn: $settings.feedOldestFirst).labelsHidden().toggleStyle(.appSwitch)
                    }
                    SettingsRow("Include watched videos in the feed") {
                        Toggle("", isOn: $settings.feedIncludeWatched).labelsHidden().toggleStyle(.appSwitch)
                    }
                    SettingsRow("Hide YouTube from Next Up and Recently Added") {
                        Toggle("", isOn: $settings.hideYouTubeFromShelves).labelsHidden().toggleStyle(.appSwitch)
                    }
                }

                SettingsGroup(title: "Playback", systemImage: "play.circle.fill") {
                    #if os(macOS)
                    SettingsRow("Player engine", detail: engineDetail) {
                        SettingsPicker(selection: $settings.enginePreference, options: Array(PlayerEnginePreference.allCases)) { $0.title }
                    }
                    #else
                    SettingsRow("Player", detail: "Videos the device can't decode itself, like MKV or VP9, are transcoded by the server. This takes processing power on the server and can lower the quality. Downloads always play the original file.") {
                        Text("AVPlayer")
                            .foregroundStyle(palette.secondaryText)
                    }
                    #endif
                    SettingsRow("When a video was started before") {
                        SettingsPicker(selection: $settings.resumeBehavior, options: Array(ResumeBehavior.allCases)) { $0.title }
                    }
                    SettingsRow("Skip back") {
                        SettingsPicker(selection: $settings.videoSkipBack, options: AppSettings.skipIntervals) { String(localized: "\(Int($0)) seconds") }
                    }
                    SettingsRow("Skip forward") {
                        SettingsPicker(selection: $settings.videoSkipForward, options: AppSettings.skipIntervals) { String(localized: "\(Int($0)) seconds") }
                    }
                    SettingsRow("Autoplay next video") {
                        Toggle("", isOn: $settings.autoplayNext).labelsHidden().toggleStyle(.appSwitch)
                    }
                    SettingsRow("Intros, credits, and sponsor segments", detail: "Uses Jellyfin media segments, e.g. from intro-skipper or SponsorBlock plugins.") {
                        SettingsPicker(selection: $settings.segmentSkip, options: Array(SegmentSkipMode.allCases)) { $0.title }
                    }
                    #if os(macOS)
                    SettingsRow("Open player in full screen") {
                        Toggle("", isOn: $settings.openPlayerFullScreen).labelsHidden().toggleStyle(.appSwitch)
                    }
                    SettingsRow("Picture in picture when switching apps", detail: "A playing video moves into a floating window when you switch to another app and back into the player when you return.") {
                        Toggle("", isOn: $settings.autoPictureInPicture).labelsHidden().toggleStyle(.appSwitch)
                    }
                    #else
                    SettingsRow("Picture in picture when leaving the app", detail: "A playing video moves into picture in picture when you go to the Home Screen or another app, and back into the player when you return.") {
                        Toggle("", isOn: $settings.autoPictureInPicture).labelsHidden().toggleStyle(.appSwitch)
                    }
                    #endif
                    SettingsRow("Show stats when playback starts") {
                        Toggle("", isOn: $settings.showStatsOnStart).labelsHidden().toggleStyle(.appSwitch)
                    }
                    #if os(macOS)
                    SettingsRow("Hardware decoding (mpv)") {
                        Toggle("", isOn: $settings.hardwareDecoding).labelsHidden().toggleStyle(.appSwitch)
                    }
                    SettingsRow("Allow server transcoding", detail: "Plays files that neither AVPlayer nor mpv can decode, e.g. MKV or VP9 without mpv installed, by having the server convert them. This takes processing power on the server and can lower the quality. Downloads always play the original file.") {
                        Toggle("", isOn: $settings.allowTranscoding).labelsHidden().toggleStyle(.appSwitch)
                    }
                    #endif
                }

                SettingsGroup(title: "Music", systemImage: "music.note") {
                    SettingsRow("Streaming quality", detail: "Original plays the file as it is, unless the Mac can't decode it, e.g. Ogg or Opus, which the server then converts to AAC at 320 kbps. A lower quality has the server convert every song above that bitrate.") {
                        SettingsPicker(selection: $settings.musicQuality, options: Array(MusicQuality.allCases)) { $0.title }
                    }
                }

                SettingsGroup(title: "Audiobooks", systemImage: "books.vertical.fill") {
                    SettingsRow("Skip back") {
                        SettingsPicker(selection: $settings.audiobookSkipBack, options: AppSettings.skipIntervals) { String(localized: "\(Int($0)) seconds") }
                    }
                    SettingsRow("Skip forward") {
                        SettingsPicker(selection: $settings.audiobookSkipForward, options: AppSettings.skipIntervals) { String(localized: "\(Int($0)) seconds") }
                    }
                    SettingsRow("Playback speed", detail: "Applies to every audiobook. Music always plays at its own speed.") {
                        SettingsPicker(selection: Binding(get: { app.music.rate }, set: { app.music.setRate($0) }), options: PlaybackSpeed.options) { PlaybackSpeed.label($0) }
                    }
                }

                SettingsGroup(title: "Buffering", systemImage: "arrow.down.circle.fill") {
                    SliderRow(title: "Buffer ahead", value: $settings.bufferAheadSeconds, range: 30...900, step: 30,
                              format: { seconds in
                                  [seconds / 60 > 0 ? String(localized: "\(seconds / 60) min") : nil,
                                   seconds % 60 > 0 ? String(localized: "\(seconds % 60) s") : nil].compactMap { $0 }.joined(separator: " ")
                              },
                              detail: "How far ahead of the playhead the player downloads. More buffer rides out network hiccups.")
                    #if os(macOS)
                    SliderRow(title: "Memory cache (mpv)", value: $settings.cacheSizeMB, range: 128...4096, step: 128,
                              format: { $0 >= 1024 ? String(localized: "\(Double($0) / 1024, format: .number.precision(.fractionLength(1))) GB") : "\($0) MB" },
                              detail: "Upper limit for buffered data. High-bitrate files need more memory for the same buffer length.")
                    #endif
                    SliderRow(title: "Pre-buffer", value: $settings.prebufferSeconds, range: 1...15, step: 1,
                              format: { "\($0) s" },
                              detail: "Seconds of video to load before starting and after a stall, so playback doesn't stutter.")
                }

                SettingsGroup(title: "Audio & Subtitles", systemImage: "captions.bubble.fill") {
                    SettingsRow("Preferred audio language", detail: "ISO code, e.g. eng or deu. Leave empty for the file's default.") {
                        #if os(tvOS)
                        PlainTextField("eng", text: $settings.preferredAudioLanguage)
                            .padding(.horizontal, 12)
                            .frame(width: 90, height: 40)
                            .filterFieldBackground()
                        #else
                        TextField("eng", text: $settings.preferredAudioLanguage)
                            .frame(width: 90)
                        #endif
                    }
                    SettingsRow("Show subtitles by default") {
                        Toggle("", isOn: $settings.subtitlesEnabled).labelsHidden().toggleStyle(.appSwitch)
                    }
                    SettingsRow("Preferred subtitle language") {
                        #if os(tvOS)
                        PlainTextField("eng", text: $settings.preferredSubtitleLanguage)
                            .padding(.horizontal, 12)
                            .frame(width: 90, height: 40)
                            .filterFieldBackground()
                        #else
                        TextField("eng", text: $settings.preferredSubtitleLanguage)
                            .frame(width: 90)
                        #endif
                    }
                    SettingsRow("Subtitle size") {
                        StepSlider(value: $settings.subtitleScale, range: 0.6...2.0, step: 0.1)
                            .frame(width: 180)
                    }
                }

                if PlaybackSupport.hasDownloads {
                    SettingsGroup(title: "Downloads", systemImage: "arrow.down.circle.fill") {
                        SettingsRow("Space used", detail: "Downloads keep the original file, so they play exactly like streaming, including subtitles, chapters, and skippable segments.") {
                            Text("\(Format.bytes(Double(app.downloads.usedBytes))) in \(app.downloads.records.count) items")
                                .foregroundStyle(palette.secondaryText)
                        }
                        #if os(macOS)
                        if let directory = app.downloads.directoryURL {
                            SettingsRow("Location") {
                                Button("Show in Finder") {
                                    // The folder only exists while there are downloads.
                                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                                    NSWorkspace.shared.activateFileViewerSelecting([directory])
                                }
                            }
                        }
                        #endif
                        if !app.downloads.records.isEmpty {
                            Button("Remove All Downloads…") {
                                confirmingRemoveAll = true
                            }
                            .buttonStyle(AccentButtonStyle(prominent: false))
                            .confirmationDialog("Remove all downloads?", isPresented: $confirmingRemoveAll) {
                                Button("Remove All Downloads", role: .destructive) {
                                    app.downloads.removeAll()
                                }
                            } message: {
                                Text("This deletes \(Format.bytes(Double(app.downloads.usedBytes))) and cancels running downloads.")
                            }
                        }
                    }
                }

                if showsKeyboardShortcuts {
                    SettingsGroup(title: "Keyboard", systemImage: "keyboard.fill") {
                        VStack(alignment: .leading, spacing: 6) {
                            ShortcutRow(keys: "Space / K", action: "Play / pause")
                            ShortcutRow(keys: "← / →  (⇧ for 1 min)", action: "Skip back / forward")
                            ShortcutRow(keys: "↑ / ↓", action: "Volume")
                            ShortcutRow(keys: "F / double-click", action: "Full screen")
                            ShortcutRow(keys: "P  (⌥⌘P anywhere)", action: "Picture in picture")
                            ShortcutRow(keys: "I", action: "Playback stats")
                            ShortcutRow(keys: "C", action: "Cycle subtitles")
                            ShortcutRow(keys: "[ / ] / =", action: "Slower / faster / normal speed")
                            ShortcutRow(keys: "S or Return", action: "Skip intro or segment")
                            ShortcutRow(keys: "N", action: "Next video")
                            ShortcutRow(keys: "Esc", action: "Leave full screen or picture in picture, then close player")
                            ShortcutRow(keys: "⌘[  or mouse back button", action: "Go back")
                        }
                        Text("Music")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.tertiaryText)
                            .padding(.top, 8)
                        VStack(alignment: .leading, spacing: 6) {
                            ShortcutRow(keys: "Space", action: "Play / pause")
                            ShortcutRow(keys: "⌘← / ⌘→", action: "Previous / next song")
                            ShortcutRow(keys: "⌘↑ / ⌘↓", action: "Volume")
                            ShortcutRow(keys: "⌘P", action: "Show or hide Now Playing")
                            ShortcutRow(keys: "⇧⌘L", action: "Lyrics")
                        }
                        Text("Audiobooks")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.tertiaryText)
                            .padding(.top, 8)
                        VStack(alignment: .leading, spacing: 6) {
                            ShortcutRow(keys: "Space", action: "Play / pause")
                            ShortcutRow(keys: "⌘← / ⌘→", action: "Previous / next chapter")
                            ShortcutRow(keys: "⇧⌘← / ⇧⌘→", action: "Skip back / forward")
                            ShortcutRow(keys: "⌘P", action: "Show or hide Now Playing")
                        }
                    }
                }

                SettingsGroup(title: "Sync", systemImage: "icloud.fill") {
                    SettingsRow("Sync settings with iCloud", detail: "Keeps the settings the same on all your devices signed in to iCloud, as far as each device offers them. Settings for playback, like speed, subtitles, and streaming quality, stay separate on each device, and so does this setting.") {
                        Toggle("", isOn: $settings.syncsWithICloud).labelsHidden().toggleStyle(.appSwitch)
                    }
                }

                SettingsGroup(title: "Troubleshooting", systemImage: "stethoscope") {
                    SettingsRow("Playback logs", detail: "JellyJelly records what happens while a video plays, for the last 30 videos: waiting for data, network errors, changes to audio and video, and what you did. Opening the stats marks the moment in the log. Send a log to your server to read it in Jellyfin's dashboard under Logs.") {
                        #if os(macOS)
                        Button("Show in Finder") {
                            try? FileManager.default.createDirectory(at: PlaybackLog.directory, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([PlaybackLog.directory])
                        }
                        #endif
                    }
                    PlaybackLogList()
                    Divider().overlay(palette.hairline)
                    SettingsRow("Send crash reports", detail: "When the app crashes, the developer gets a report with technical details, like the place in the code, the app's version and the device model.") {
                        Toggle("", isOn: $sendsCrashReports).labelsHidden().toggleStyle(.appSwitch)
                    }
                }

                #if os(macOS)
                SettingsGroup(title: "Updates", systemImage: "arrow.triangle.2.circlepath.circle.fill") {
                    SettingsRow("Version") {
                        HStack(spacing: 10) {
                            Text(updater.version)
                                .foregroundStyle(palette.secondaryText)
                            Button("Check Now") { updater.checkForUpdates() }
                                .disabled(!updater.canCheckForUpdates)
                        }
                    }
                    SettingsRow("Check for updates automatically") {
                        Toggle("", isOn: $updater.automaticallyChecksForUpdates).labelsHidden().toggleStyle(.appSwitch)
                    }
                    SettingsRow("Download and install updates automatically", detail: "Updates are installed the next time JellyJelly quits.") {
                        Toggle("", isOn: $updater.automaticallyDownloadsUpdates).labelsHidden().toggleStyle(.appSwitch)
                            .disabled(!updater.automaticallyChecksForUpdates)
                    }
                }
                #endif

                SettingsGroup(title: "Account", systemImage: "person.crop.circle.fill") {
                    SettingsRow("Server") {
                        Text("\(app.serverName ?? "") · Jellyfin \(app.serverVersion ?? "?")")
                            .foregroundStyle(palette.secondaryText)
                    }
                    SettingsRow("Address") {
                        Text(app.client?.serverURL.absoluteString ?? "")
                            .foregroundStyle(palette.secondaryText)
                            .selectableText()
                    }
                    SettingsRow("Signed in as") {
                        Text(app.user?.name ?? "")
                            .foregroundStyle(palette.secondaryText)
                    }
                    #if os(macOS)
                    SettingsRow("mpv") {
                        Text(LibMPV.shared.map { "Loaded from \($0.path) (API \($0.version))" } ?? "Not installed — run `brew install mpv`")
                            .foregroundStyle(palette.secondaryText)
                            .selectableText()
                    }
                    #else
                    SettingsRow("Version") {
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                            .foregroundStyle(palette.secondaryText)
                    }
                    #endif
                    if app.phase == .signedIn {
                        Button("Sign Out") {
                            Task { await app.signOut() }
                        }
                        .buttonStyle(AccentButtonStyle(prominent: false))
                    }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, 60)
            .padding(.top, embedded ? 0 : 24)
            .frame(maxWidth: Metrics.isTV ? .infinity : 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: embedded ? .top : [])
        .background(embedded ? Color.clear : palette.backgroundBottom)
    }

    /// Shortcuts need a keyboard, which only a Mac or an iPad has.
    private var showsKeyboardShortcuts: Bool {
        #if os(macOS)
        true
        #else
        UIDevice.current.userInterfaceIdiom == .pad
        #endif
    }

    #if os(macOS)
    private var engineDetail: LocalizedStringKey {
        if PlaybackSupport.hasMPV {
            return "Automatic uses AVPlayer, which needs fewer resources, whenever macOS can decode the file itself, and mpv for everything else, like MKV and WebM files. Both play the original file; the server never transcodes."
        }
        if app.settings.transcodingEnabled {
            return "mpv is not installed, so the server transcodes files macOS can't decode itself. Install it with `brew install mpv` to play them directly."
        }
        return "mpv is not installed, so only MP4/MOV files with codecs macOS decodes itself can be played. Install it with `brew install mpv`."
    }

    /// Starts a fresh instance, then quits this one; quitting saves the resume point of a running video.
    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else {
                return
            }
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }
    #endif
}

/// The playback logs kept, newest first, each to send to the server, and on the Mac to open, or on iOS to share.
private struct PlaybackLogList: View {
    private enum Upload: Equatable {
        case sending
        case sent(String)
        case failed(String)
    }

    private static let collapsedCount = 5

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var sessions: [PlaybackLog.Session] = []
    @State private var showsAll = false
    @State private var uploads: [URL: Upload] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if sessions.isEmpty {
                Text("No videos played yet.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.tertiaryText)
            }
            ForEach(showsAll ? sessions : Array(sessions.prefix(Self.collapsedCount))) { session in
                if Metrics.isPhone {
                    SettingsRowLayout {
                        label(session)
                        actions(session)
                    }
                } else {
                    HStack(alignment: .center, spacing: 16) {
                        label(session)
                        Spacer(minLength: 20)
                        actions(session)
                    }
                }
            }
            if !sessions.isEmpty {
                HStack(spacing: 12) {
                    if !showsAll, sessions.count > Self.collapsedCount {
                        Button("Show All \(sessions.count) Logs") {
                            showsAll = true
                        }
                    }
                    Button("Delete All Logs") {
                        PlaybackLog.shared.removeAll()
                        uploads = [:]
                        reload()
                    }
                }
                .buttonStyle(AccentButtonStyle(prominent: false))
            }
        }
        .onAppear(perform: reload)
    }

    private func label(_ session: PlaybackLog.Session) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: session.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
            Group {
                switch uploads[session.url] {
                case let .sent(name):
                    Text("Sent to the server as \(name).")
                case let .failed(message):
                    Text("Couldn't send the log: \(message)")
                default:
                    Text(verbatim: "\(session.date.formatted(date: .abbreviated, time: .shortened)) · \(Format.bytes(Double(session.size)))")
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(palette.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actions(_ session: PlaybackLog.Session) -> some View {
        HStack(spacing: 10) {
            #if os(macOS)
            Button("Open") {
                NSWorkspace.shared.open(session.url)
            }
            #elseif os(iOS)
            ShareLink(item: session.url) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            #endif
            Button {
                send(session)
            } label: {
                switch uploads[session.url] {
                case .sending: Text("Sending…")
                case .sent: Text("Sent")
                default: Text("Send to Server")
                }
            }
            .disabled(uploads[session.url] == .sending || app.client == nil)
        }
        .buttonStyle(AccentButtonStyle(prominent: false, size: Metrics.isTV ? 1 : 0.85))
    }

    private func reload() {
        sessions = PlaybackLog.shared.sessions()
    }

    private func send(_ session: PlaybackLog.Session) {
        guard let client = app.client else {
            return
        }
        uploads[session.url] = .sending
        Task {
            let text = await Task.detached(priority: .userInitiated) {
                PlaybackLog.shared.uploadText(of: session)
            }.value
            guard let text else {
                uploads[session.url] = .failed(String(localized: "The log can't be read."))
                return
            }
            do {
                uploads[session.url] = .sent(try await client.uploadClientLog(text))
            } catch APIError.http(403, _) {
                uploads[session.url] = .failed(String(localized: "The server doesn't accept logs from apps."))
            } catch {
                uploads[session.url] = .failed(error.localizedDescription)
            }
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    var title: LocalizedStringKey
    var systemImage: String
    @ViewBuilder var content: () -> Content
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.06)))
        }
    }
}

private struct SettingsRow<Control: View>: View {
    var title: LocalizedStringKey
    var detail: LocalizedStringKey?
    @ViewBuilder var control: () -> Control
    @Environment(\.palette) private var palette

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control
    }

    var body: some View {
        if Metrics.isPhone {
            SettingsRowLayout {
                label
                control()
            }
        } else {
            HStack(alignment: .center, spacing: 16) {
                label
                Spacer(minLength: 20)
                control()
            }
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if let detail {
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Puts a setting's control beside its title, or below it when the control would leave the title too
/// little room and break it into many lines, like a menu with long options on the iPhone. A title without
/// a control gets the whole width.
private struct SettingsRowLayout: Layout {
    var spacing: CGFloat = 20
    var lineSpacing: CGFloat = 10
    /// How much of the row's width the title keeps at least when the control sits beside it.
    var titleShare: CGFloat = 0.55

    private func arrangement(width: CGFloat?, subviews: Subviews) -> (stacked: Bool, title: CGSize, control: CGSize) {
        guard subviews.count == 2 else {
            return (false, .zero, .zero)
        }
        let control = subviews[1].sizeThatFits(.unspecified)
        guard let width else {
            let title = subviews[0].sizeThatFits(.unspecified)
            return (false, title, control)
        }
        if control.width + spacing <= width * (1 - titleShare) {
            let title = subviews[0].sizeThatFits(ProposedViewSize(width: width - control.width - spacing, height: nil))
            return (false, title, control)
        }
        let title = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return (true, title, subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        if subviews.count == 1 {
            let title = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            return CGSize(width: proposal.width ?? title.width, height: title.height)
        }
        let (stacked, title, control) = arrangement(width: proposal.width, subviews: subviews)
        if stacked {
            return CGSize(width: proposal.width ?? max(title.width, control.width), height: title.height + lineSpacing + control.height)
        }
        return CGSize(width: proposal.width ?? title.width + spacing + control.width, height: max(title.height, control.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        if subviews.count == 1 {
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
            return
        }
        guard subviews.count == 2 else {
            return
        }
        let (stacked, title, control) = arrangement(width: bounds.width, subviews: subviews)
        if stacked {
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: title.height))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + title.height + lineSpacing),
                              proposal: ProposedViewSize(control))
        } else {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                              proposal: ProposedViewSize(width: bounds.width - control.width - spacing, height: title.height))
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(control))
        }
    }
}

private struct SliderRow: View {
    var title: LocalizedStringKey
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step: Int
    var format: (Int) -> String
    var detail: LocalizedStringKey
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(format(value))
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(palette.accent)
            }
            StepSlider(value: Binding(get: { Double(value) }, set: { value = Int($0) }),
                       range: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.tertiaryText)
        }
    }
}

private struct ShortcutRow: View {
    var keys: LocalizedStringKey
    var action: LocalizedStringKey
    @Environment(\.palette) private var palette

    var body: some View {
        HStack {
            Text(keys)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.accent)
                .frame(width: 230, alignment: .leading)
            Text(action)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
        }
    }
}

private struct ThemeSwatch: View {
    var scheme: ThemeScheme
    var selected: Bool
    var action: () -> Void

    var body: some View {
        let palette = scheme.palette
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    palette.backgroundGradient
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(palette.sidebar).frame(width: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(palette.accent).frame(width: 40, height: 6)
                            HStack(spacing: 4) {
                                ForEach(0..<3) { _ in
                                    RoundedRectangle(cornerRadius: 3).fill(palette.surface).frame(height: 20)
                                }
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? palette.accent : .white.opacity(0.1), lineWidth: selected ? 2.5 : 1))
                HStack(spacing: 6) {
                    Circle().fill(palette.accent).frame(width: 9, height: 9)
                    Text(scheme.title)
                        .font(.system(size: 12, weight: selected ? .bold : .medium))
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accent)
                    }
                }
            }
        }
        .buttonStyle(.appPlain)
    }
}

/// A picker for a setting. The TV's picker would list every option in the row, so there it's a menu,
/// like the sort menus, labeled with the current option.
private struct SettingsPicker<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [Value]
    var title: (Value) -> String

    @Environment(\.palette) private var palette

    var body: some View {
        #if os(tvOS)
        Menu {
            Picker("", selection: $selection) {
                items
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Text(title(selection))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(palette.text)
        }
        .menuStyle(.button)
        .buttonStyle(.menuLabel)
        .fixedSize()
        #else
        Picker("", selection: $selection) {
            items
        }
        .labelsHidden()
        .fixedSize()
        #endif
    }

    private var items: some View {
        ForEach(options, id: \.self) { option in
            Text(title(option)).tag(option)
        }
    }
}

#if os(tvOS)
/// A switch in the app's colors, as the TV's toggle is a button that reads "On" or "Off" on a light platter.
struct TVSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        TVSwitch(configuration: configuration)
    }

    private struct TVSwitch: View {
        let configuration: Configuration
        @Environment(\.palette) private var palette

        var body: some View {
            Button {
                configuration.isOn.toggle()
            } label: {
                HStack(spacing: 12) {
                    configuration.label
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                    ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule()
                            .fill(configuration.isOn ? AnyShapeStyle(palette.accent) : AnyShapeStyle(.white.opacity(0.2)))
                        Circle()
                            .fill(.white)
                            .padding(2)
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    }
                    .frame(width: 42, height: 24)
                    .animation(.spring(response: 0.25), value: configuration.isOn)
                }
            }
            .buttonStyle(.appPlain)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
        }
    }
}

extension ToggleStyle where Self == TVSwitchToggleStyle {
    static var appSwitch: TVSwitchToggleStyle { TVSwitchToggleStyle() }
}
#else
extension ToggleStyle where Self == SwitchToggleStyle {
    static var appSwitch: SwitchToggleStyle { .switch }
}
#endif
