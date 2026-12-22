import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    #if os(tvOS)
    @FocusedValue(\.playAction) private var focusedPlayAction
    #endif
    @State private var topSafeArea: CGFloat = 0

    var body: some View {
        @Bindable var app = app
        ZStack {
            palette.backgroundGradient.ignoresSafeArea()

            switch app.phase {
            case .launching:
                SplashView()
                    .platformCanvas()
            case .signedOut:
                LoginView()
                    .platformCanvas()
                    .transition(.opacity)
            case .signedIn:
                MainView()
                    #if os(tvOS)
                    // The focus engine would otherwise move from the player to the pages behind it.
                    .disabled(app.showsFullPlayer)
                    #endif
                    .transition(.opacity)
            }

            // The TV shows Now Playing in a tab, and asks where to resume with an alert.
            #if !os(tvOS)
            if app.showsNowPlaying, app.phase == .signedIn, app.music.current != nil {
                NowPlayingView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(4)
            }

            if let request = app.resumePrompt {
                ResumePrompt(request: request)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(5)
            }
            #endif

            // The mini player is the same view, shrunk into the corner, so the video moves there in one piece.
            if let player = app.player, app.showsPlayer {
                PlayerView(model: player)
                    .platformCanvas()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        #if os(iOS)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topSafeArea = $0 }
        .environment(\.topSafeArea, topSafeArea)
        #endif
        .animation(.easeInOut(duration: 0.25), value: app.phase)
        .animation(.easeInOut(duration: 0.2), value: app.showsPlayer)
        .animation(.easeInOut(duration: 0.18), value: app.resumePrompt?.id)
        .animation(.spring(response: 0.4, dampingFraction: 0.9), value: app.showsNowPlaying)
        .sheet(item: $app.playlistSheet) { request in
            PlaylistEditor(request: request)
                .environment(app)
                .environment(\.palette, palette)
        }
        .task {
            await app.restoreSession()
        }
        #if os(tvOS)
        .onOpenURL { url in
            app.openLink(url)
        }
        .alert(
            app.resumePrompt?.item.displayName ?? "",
            isPresented: Binding(
                get: { app.resumePrompt != nil },
                set: { if !$0 { app.resumePrompt = nil } }
            ),
            presenting: app.resumePrompt
        ) { request in
            Button("Resume from \(Format.time(request.item.resumePosition))") {
                app.resumePrompt = nil
                app.play(request.item, queue: request.queue, mode: .resume)
            }
            Button("Start Over") {
                app.resumePrompt = nil
                app.play(request.item, queue: request.queue, mode: .beginning)
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            if let series = request.item.seriesName {
                Text(series)
            }
        }
        // The remote's play button plays the item that has focus, or else plays or pauses the music.
        // The video player takes it while it shows.
        .onPlayPauseCommand(perform: app.player == nil && (focusedPlayAction != nil || app.music.current != nil) ? {
            if let focusedPlayAction {
                focusedPlayAction.run()
            } else {
                app.music.togglePlayPause()
            }
        } : nil)
        #endif
        .alert("Something went wrong", isPresented: Binding(
            get: { app.errorMessage != nil && !app.showsFullPlayer },
            set: { if !$0 { app.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.errorMessage ?? "")
        }
        .confirmationDialog(
            "Download “\(app.downloadRequest?.container.displayName ?? "")”?",
            isPresented: Binding(
                get: { app.downloadRequest != nil },
                set: { if !$0 { app.downloadRequest = nil } }
            ),
            titleVisibility: .visible,
            presenting: app.downloadRequest
        ) { request in
            let unwatched = request.unwatched
            if !unwatched.isEmpty, unwatched.count < request.items.count {
                Button("Download \(unwatched.count) Unwatched (\(Format.bytes(Double(DownloadRequest.size(of: unwatched)))))") {
                    app.downloads.enqueue(unwatched)
                }
            }
            if !request.items.isEmpty {
                Button("Download All \(request.items.count) (\(Format.bytes(Double(DownloadRequest.size(of: request.items)))))") {
                    app.downloads.enqueue(request.items)
                }
            }
            Button(request.items.isEmpty ? "OK" : "Cancel", role: .cancel) {}
        } message: { request in
            Text(downloadMessage(request))
        }
    }

    private func downloadMessage(_ request: DownloadRequest) -> String {
        if request.items.isEmpty {
            return String(localized: "Everything in it is already downloaded.")
        }
        var message = if request.isAudiobook {
            String(localized: "\(request.items.count) files of this audiobook aren't downloaded yet.")
        } else if request.container.isMusic {
            String(localized: "\(request.items.count) songs aren't downloaded yet.")
        } else if app.isYouTube(request.container) {
            String(localized: "\(request.items.count) videos aren't downloaded yet, \(request.unwatched.count) of them unwatched.")
        } else {
            String(localized: "\(request.items.count) items aren't downloaded yet, \(request.unwatched.count) of them unwatched.")
        }
        if let free = app.downloads.availableBytes {
            message += " " + String(localized: "\(Format.bytes(Double(free))) of disk space is free.")
        }
        return message
    }
}

struct SplashView: View {
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 18) {
            AppMark(size: 84)
            ProgressView().controlSize(.small).tint(palette.accent)
        }
    }
}

/// The JellyJelly wordmark glyph: a jellyfish bell with a play symbol.
struct AppMark: View {
    var size: CGFloat = 40
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(LinearGradient(colors: [palette.accent, palette.accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.42, weight: .black))
                .foregroundStyle(palette.onAccent)
                .offset(x: size * 0.03)
        }
        .frame(width: size, height: size)
        .shadow(color: palette.accent.opacity(0.45), radius: size * 0.2)
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        #if os(iOS)
        if sizeClass == .compact {
            CompactTabView()
        } else {
            sidebarLayout
        }
        #elseif os(tvOS)
        CompactTabView()
        #else
        sidebarLayout
        #endif
    }

    private var sidebarLayout: some View {
        HStack(spacing: 0) {
            Sidebar()
            ContentStack()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(edges: [.top, .horizontal])
    }
}

/// Where a navigation stack is: its section page and the pages opened from there.
struct NavigationPlace: Hashable {
    var section: SidebarSection
    var path: [Route]
}

/// Keeps every screen of the navigation stack alive so scroll positions survive "Back".
struct ContentStack: View {
    /// The place to show instead of the app's current one. The phone's tabs keep the stack of a tab
    /// that isn't selected alive this way, so it's still loaded when switching back to it.
    var place: NavigationPlace?

    @Environment(AppModel.self) private var app
    private var section: SidebarSection { place?.section ?? app.section }
    private var path: [Route] { place?.path ?? app.path }
    @Environment(\.palette) private var palette
    @Environment(\.isCompactLayout) private var isCompactLayout
    @Environment(\.topSafeArea) private var topSafeArea
    /// How far the top page is pulled aside by swiping back from the screen's edge.
    @State private var swipeOffset: CGFloat = 0
    @State private var width: CGFloat = 0

    private var canGoBack: Bool { !path.isEmpty || returnsToBrowse }

    /// In the compact layout, a page opened from the More tab goes back to its list.
    private var returnsToBrowse: Bool {
        guard isCompactLayout, path.isEmpty else {
            return false
        }
        switch section {
        case .search, .favorites, .downloads, .library, .settings: return true
        case let .audiobooks(id): return id != app.audiobookLibraries.first?.id
        case .music: return !app.hasMusic
        case .subscriptions: return !app.hasYouTube
        case .home, .browse: return false
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            sectionView
                // Section pages have no back button on the Mac; the one leading back to the Library tab needs room.
                .environment(\.topSafeArea, topSafeArea + (returnsToBrowse ? 44 : 0))
                .background { pageBackground }
                .opacity(path.isEmpty || isRevealed(-1) ? 1 : 0)
                .allowsHitTesting(path.isEmpty)
                .offset(x: layerOffset(-1))
                .id(section)

            ForEach(Array(path.enumerated()), id: \.offset) { index, route in
                routeView(route)
                    .id(route)
                    .background { pageBackground }
                    .opacity(index == path.count - 1 || isRevealed(index) ? 1 : 0)
                    .allowsHitTesting(index == path.count - 1)
                    .offset(x: layerOffset(index))
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            // The remote's Menu button goes back on the TV.
            if canGoBack, !Metrics.isTV {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        goBack()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(CircleIconButtonStyle(size: 38))
                .help("Back (⌘[)")
                .padding(.leading, Metrics.isPhone ? 12 : 24)
                .pageTopPadding(34)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            // The sidebar shows it otherwise.
            if isCompactLayout && app.isOffline {
                OfflineBanner()
                    .pageTopPadding(34)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: app.isOffline)
        .animation(.easeOut(duration: 0.22), value: path.count)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // The compact layout shows the player in the tab bar instead.
            if !isCompactLayout {
                NowPlayingBar()
            }
        }
        .animation(.easeOut(duration: 0.25), value: app.music.current == nil)
        #if os(tvOS)
        // Without a page to go back to, the Menu button moves focus to the tab bar, and from there leaves the app.
        .onExitCommand(perform: canGoBack ? { withAnimation(.easeOut(duration: 0.2)) { goBack() } } : nil)
        #endif
        #if os(iOS)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(EdgeSwipeGesture(isEnabled: canGoBack) { translation in
            swipeOffset = max(0, translation)
        } onEnded: { translation, velocity in
            finishSwipe(translation: translation, velocity: velocity)
        })
        #endif
    }

    /// The app's background behind every page, so a page moving aside while swiping back or opening
    /// covers the one below instead of showing through it. It reaches as far as the one behind the stack.
    private var pageBackground: some View {
        palette.backgroundGradient.ignoresSafeArea()
    }

    private func goBack() {
        if path.isEmpty {
            app.section = .browse
        } else {
            app.goBack()
        }
    }

    /// The index of the page on top, where -1 stands for the section page.
    private var topIndex: Int { path.count - 1 }

    /// Whether a page shows because the one above it is being swiped away.
    private func isRevealed(_ index: Int) -> Bool {
        swipeOffset > 0 && index == topIndex - 1
    }

    /// The top page follows the finger, while the one below slides in a little behind it, like in a navigation stack.
    private func layerOffset(_ index: Int) -> CGFloat {
        if index == topIndex {
            return swipeOffset
        }
        if isRevealed(index) {
            return -(width - swipeOffset) * 0.3
        }
        return 0
    }

    /// Goes back once the page is swiped far or fast enough, otherwise lets it snap back.
    private func finishSwipe(translation: CGFloat, velocity: CGFloat) {
        guard translation > width * 0.35 || (velocity > 500 && translation > 0) else {
            withAnimation(.spring(duration: 0.3)) {
                swipeOffset = 0
            }
            return
        }
        withAnimation(.easeOut(duration: 0.2)) {
            swipeOffset = width
        } completion: {
            // The page is off screen already, so it shouldn't animate out a second time.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                goBack()
                swipeOffset = 0
            }
        }
    }

    @ViewBuilder
    private var sectionView: some View {
        switch section {
        case .home:
            HomeView()
        case .subscriptions:
            SubscriptionsView()
        case .search:
            SearchView()
        case .favorites:
            FavoritesView()
        case .downloads:
            DownloadsView()
        case let .library(id):
            if let library = app.libraries.first(where: { $0.id == id }) {
                LibraryView(library: library)
            } else {
                LoadingView()
            }
        case .music(.listenNow):
            MusicHomeView()
        case let .music(section):
            MusicBrowseView(section: section)
        case let .audiobooks(id):
            if let library = app.audiobookLibraries.first(where: { $0.id == id }) {
                AudiobooksView(library: library)
            } else {
                LoadingView()
            }
        case .settings:
            SettingsView(embedded: true)
        case .browse:
            LibraryBrowseView()
        }
    }

    @ViewBuilder
    private func routeView(_ route: Route) -> some View {
        switch route {
        case let .item(item):
            if item.isAlbum {
                AlbumView(album: item)
            } else if item.isArtist {
                ArtistView(artist: item)
            } else if item.isPlaylist {
                PlaylistView(playlist: item)
            } else if item.isSeries && app.isYouTube(item) {
                ChannelView(channel: item)
            } else if item.isSeries {
                SeriesView(series: item)
            } else if item.isContainer {
                LibraryView(library: item)
            } else {
                ItemDetailView(item: item)
            }
        case let .library(library):
            LibraryView(library: library)
        case let .audiobook(seed):
            AudiobookView(seed: seed)
        }
    }
}

struct ResumePrompt: View {
    var request: PlayRequest
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { app.resumePrompt = nil }
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    RemoteImage(url: app.client?.thumbURL(request.item, width: 900))
                        .frame(width: 460, height: 230)
                        .clipped()
                    LinearGradient(colors: [.clear, palette.surface], startPoint: .center, endPoint: .bottom)
                    if let progress = request.item.progress {
                        ProgressStrip(progress: progress)
                    }
                }
                .frame(width: 460, height: 230)
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(request.item.displayName)
                            .font(.system(size: 18, weight: .bold))
                            .lineLimit(2)
                        if let series = request.item.seriesName {
                            Text(series)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                    HStack(spacing: 10) {
                        Button {
                            let request = request
                            app.resumePrompt = nil
                            app.play(request.item, queue: request.queue, mode: .resume)
                        } label: {
                            Label("Resume from \(Format.time(request.item.resumePosition))", systemImage: "play.fill")
                        }
                        .buttonStyle(AccentButtonStyle())
                        #if !os(tvOS)
                        .keyboardShortcut(.defaultAction)
                        #endif
                        Button {
                            let request = request
                            app.resumePrompt = nil
                            app.play(request.item, queue: request.queue, mode: .beginning)
                        } label: {
                            Label("Start Over", systemImage: "backward.end.fill")
                        }
                        .buttonStyle(AccentButtonStyle(prominent: false))
                    }
                }
                .padding(24)
            }
            .frame(width: 460)
            .background(palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1)))
            .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
            #if os(macOS) || os(tvOS)
            .onExitCommand { app.resumePrompt = nil }
            #else
            .onKeyPress(.escape) {
                app.resumePrompt = nil
                return .handled
            }
            #endif
        }
    }
}

#if os(iOS)
/// Swiping from the screen's left edge, like going back in a navigation stack. It takes precedence over
/// scroll views, so swiping back works on pages with carousels too.
struct EdgeSwipeGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var onChanged: (CGFloat) -> Void
    /// Called with the distance and speed of the swipe, both zero when it was cancelled.
    var onEnded: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = .left
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed:
            onChanged(translation)
        case .ended:
            onEnded(translation, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed:
            onEnded(0, 0)
        default:
            break
        }
    }
}
#endif

extension View {
    /// Lays out a screen at the TV's scale there, see `tvCanvas()`; elsewhere it stays as it is.
    func platformCanvas() -> some View {
        #if os(tvOS)
        tvCanvas()
        #else
        self
        #endif
    }
}
