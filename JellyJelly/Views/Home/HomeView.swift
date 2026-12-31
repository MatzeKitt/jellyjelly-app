import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    @State private var feed = FeedModel(pageSize: 24)
    @State private var continueWatching: [BaseItem] = []
    @State private var audiobooks: [Audiobook] = []
    @State private var nextUp: [BaseItem] = []
    @State private var latest: [(library: BaseItem, items: [BaseItem])] = []
    @State private var heroFallback: [BaseItem] = []
    @State private var loaded = false

    /// Everything started and not finished: videos, audiobooks, and albums and playlists, the one played last first.
    private var continueEntries: [ContinueEntry] {
        let music = app.hasMusic ? app.music.continueList.entries.map(ContinueEntry.music) : []
        let entries = continueWatching.map(ContinueEntry.video) + audiobooks.filter { !$0.isFinished }.map(ContinueEntry.book) + music
        return entries.sorted { $0.date > $1.date }
    }

    private var heroItems: [BaseItem] {
        let fromFeed = feed.items.filter { !$0.isPlayed }.prefix(6)
        return fromFeed.isEmpty ? Array(heroFallback.prefix(6)) : Array(fromFeed)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 44) {
                if !heroItems.isEmpty {
                    HeroCarousel(items: heroItems, queue: feed.items)
                } else {
                    Color.clear.frame(height: 60)
                }

                let continuing = continueEntries
                if !continuing.isEmpty {
                    ContinueShelf(entries: continuing)
                }

                if app.hasYouTube {
                    FeedSection(feed: feed, limit: 24)
                }

                if !nextUp.isEmpty {
                    Shelf(title: String(localized: "Next Up")) {
                        ForEach(nextUp) { item in
                            LandscapeCard(item: item) {
                                app.play(item, queue: [])
                            }
                            .keptFocus(id: item.id)
                        }
                    }
                    .keepsFocus(among: nextUp.map(\.id))
                }

                ForEach(latest, id: \.library.id) { entry in
                    Shelf(title: String(localized: "Recently Added"), subtitle: entry.library.displayName) {
                        ForEach(entry.items) { item in
                            if app.isYouTubeLibrary(entry.library.id) {
                                // Single videos: the thumbnail plays, continuing with the older ones.
                                LandscapeCard(item: item) {
                                    play(item, in: entry.items)
                                }
                                .keptFocus(id: item.id)
                            } else if entry.library.collectionType == "movies" || entry.library.collectionType == "tvshows" {
                                PosterCard(item: item) { app.open(item) }
                            } else {
                                LandscapeCard(item: item, width: 300) { app.open(item) }
                            }
                        }
                    }
                    .keepsFocus(among: entry.items.map(\.id))
                }

                if loaded && heroItems.isEmpty && continuing.isEmpty && feed.items.isEmpty && nextUp.isEmpty && latest.isEmpty {
                    if app.isOffline {
                        EmptyStateView(systemImage: "wifi.slash", title: String(localized: "The server can't be reached"),
                                       message: String(localized: "There's nothing saved for this page yet. Everything you downloaded is in Downloads."))
                            .frame(height: 400)
                    } else {
                        EmptyStateView(systemImage: "sparkles.tv", title: String(localized: "Nothing here yet"),
                                       message: String(localized: "Add some media to your Jellyfin libraries and it will show up here."))
                            .frame(height: 400)
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: .top)
        .pullToRefresh {
            await app.loadChannels()
            await load()
        }
        .task(id: app.refreshGeneration) {
            await load()
        }
        .onChange(of: app.lastChange) { _, change in
            feed.apply(change, includeWatched: app.settings.feedIncludeWatched)
            continueWatching.apply(change)
            // Only the position: a watched item that's being watched again stays watched.
            if let change, change.userData?.playbackPositionTicks == 0 {
                continueWatching.removeAll { $0.id == change.itemId }
            }
            nextUp.apply(change)
            for index in latest.indices {
                latest[index].items.apply(change)
            }
            if let change {
                for index in audiobooks.indices {
                    audiobooks[index].apply(change.itemId, change.userData)
                }
            }
            #if os(tvOS)
            updateTopShelf()
            #endif
        }
        #if os(tvOS)
        .onChange(of: app.music.continueList.entries) {
            updateTopShelf()
        }
        #endif
    }

    private func load() async {
        guard let client = app.client else {
            return
        }
        if app.libraries.isEmpty {
            await app.loadLibraries()
        }
        async let feedLoad: Void = feed.reload(app, keepCount: loaded)
        async let resume = client.resumeItems(limit: 20)
        async let upNext = client.nextUp(limit: 24)
        async let books = app.audiobooksInProgress()

        let hideYouTube = app.settings.hideYouTubeFromShelves
        nextUp = ((try? await upNext) ?? []).filter { !(hideYouTube && app.isYouTube($0)) }
        continueWatching = (try? await resume) ?? []
        audiobooks = await books
        await feedLoad

        var shelves: [(BaseItem, [BaseItem])] = []
        for library in app.libraries where !(hideYouTube && app.isYouTubeLibrary(library.id)) {
            // Videos of a YouTube library show up one by one instead of as their channels.
            let groupItems = !app.isYouTubeLibrary(library.id)
            if let items = try? await client.latest(parentId: library.id, limit: 20, groupItems: groupItems), !items.isEmpty {
                shelves.append((library, items))
            }
        }
        latest = shelves.map { (library: $0.0, items: $0.1) }
        if !app.hasYouTube {
            heroFallback = shelves.flatMap(\.1).filter { client.backdropURL($0) != nil }
        }
        loaded = true
        #if os(tvOS)
        updateTopShelf()
        #endif
    }

    #if os(tvOS)
    /// Shows Continue and Next Up on the Top Shelf. While the server can't be reached, it keeps what it showed
    /// before, rather than only the downloads.
    private func updateTopShelf() {
        guard loaded, !app.isOffline else {
            return
        }
        app.saveTopShelf([
            TopShelfContent.Section(title: String(localized: "Continue"),
                                    items: continueEntries.compactMap { $0.topShelfItem(app) }),
            TopShelfContent.Section(title: String(localized: "Next Up"),
                                    items: nextUp.compactMap { app.topShelfItem(video: $0, id: "next-" + $0.id) }),
        ])
    }
    #endif

    private func play(_ item: BaseItem, in items: [BaseItem]) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else {
            app.play(item)
            return
        }
        app.play(item, queue: Array(items[(index + 1)...]))
    }
}

// MARK: - Continue

/// Something started and not finished.
private enum ContinueEntry: Identifiable {
    case video(BaseItem)
    case book(Audiobook)
    case music(MusicContinueList.Entry)

    var id: String {
        switch self {
        case let .video(item): "video-" + item.id
        case let .book(book): "book-" + book.id
        case let .music(entry): "music-" + entry.id
        }
    }

    var date: Date {
        switch self {
        case let .video(item): item.userData?.lastPlayedDate ?? .distantPast
        case let .book(book): book.lastPlayedDate ?? .distantPast
        case let .music(entry): entry.date
        }
    }

    #if os(tvOS)
    @MainActor
    func topShelfItem(_ app: AppModel) -> TopShelfContent.Item? {
        let shelfId = "continue-" + id
        return switch self {
        case let .video(item): app.topShelfItem(video: item, id: shelfId)
        case let .book(book): app.topShelfItem(book: book, id: shelfId)
        case let .music(entry): app.topShelfItem(music: entry, id: shelfId)
        }
    }
    #endif
}

/// Videos, audiobooks, and albums and playlists to continue, in one row. Clicking one continues it where
/// it was left; the square covers are as high as the video thumbnails.
private struct ContinueShelf: View {
    var entries: [ContinueEntry]

    @Environment(AppModel.self) private var app

    private let videoWidth: CGFloat = 320
    private var coverSize: CGFloat { videoWidth * 9 / 16 }

    var body: some View {
        Shelf(title: String(localized: "Continue")) {
            ForEach(entries) { entry in
                card(for: entry)
                    .keptFocus(id: entry.id)
            }
        }
        .keepsFocus(among: entries.map(\.id))
    }

    @ViewBuilder
    private func card(for entry: ContinueEntry) -> some View {
        switch entry {
        case let .video(item):
            LandscapeCard(item: item, width: videoWidth) {
                app.play(item)
            }
        case let .book(book):
            BookCard(book: book, width: coverSize) {
                app.playAudiobook(book.item)
            }
        case let .music(entry):
            MusicCard(item: entry.item, width: coverSize, subtitle: subtitle(of: entry),
                      action: { app.continueMusic(entry) }, playAction: { app.continueMusic(entry) },
                      extraMenu: AnyView(Button {
                          app.music.continueList.remove(entry.id)
                      } label: {
                          Label("Remove from Continue", systemImage: "xmark.circle")
                      }))
        }
    }

    private func subtitle(of entry: MusicContinueList.Entry) -> String? {
        entry.songName.map { String(localized: "Continues with “\($0)”") }
    }
}

// MARK: - Feed

/// The subscription feed: a channel strip and a grid of the newest unwatched videos.
struct FeedSection: View {
    var feed: FeedModel
    /// Shows at most this many videos with a link to the full feed; nil shows all with paging.
    var limit: Int?

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    private var visible: [BaseItem] {
        limit.map { Array(feed.items.prefix($0)) } ?? feed.items
    }

    /// The title with the number of unwatched videos and the sort order. The iPhone gives the title a line
    /// of its own and puts the rest below it.
    @ViewBuilder
    private var header: some View {
        let title = String(localized: "New from Your Channels")
        let unwatched = feed.total > 0 ? String(localized: "\(feed.total) unwatched") : nil
        if Metrics.isPhone {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: title)
                HStack(alignment: .center) {
                    if let unwatched {
                        Text(unwatched)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.accent)
                    }
                    Spacer()
                    orderMenu
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: title, subtitle: unwatched)
                Spacer()
                orderMenu
            }
        }
    }

    private var orderMenu: some View {
        FeedOrderMenu {
            Task { await feed.reload(app) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
                .padding(.horizontal, Metrics.pagePadding)

            ChannelStrip(selection: Binding(
                get: { feed.channelFilter },
                set: { value in
                    feed.channelFilter = value
                    Task { await feed.reload(app) }
                }
            ))

            if feed.items.isEmpty {
                if feed.hasLoaded, feed.searchTerm != nil {
                    EmptyStateView(systemImage: "line.3.horizontal.decrease", title: String(localized: "Nothing to show"), message: String(localized: "Try a different filter."))
                        .frame(height: 260)
                } else if feed.hasLoaded {
                    EmptyStateView(systemImage: "checkmark.seal", title: String(localized: "You're all caught up"),
                                   message: feed.channelFilter == nil
                                       ? String(localized: "There are no unwatched videos in your channels.")
                                       : String(localized: "No unwatched videos from this channel."))
                        .frame(height: 260)
                } else {
                    LoadingView().frame(height: 260)
                }
            } else {
                VideoGrid(items: visible) { item in
                    play(item)
                } onReachEnd: {
                    if limit == nil {
                        Task { await feed.loadMore(app) }
                    }
                }

                if let limit, feed.total > limit {
                    Button {
                        app.section = .subscriptions
                    } label: {
                        Label("Show All \(feed.total) Videos", systemImage: "arrow.right")
                            .labelStyle(TrailingIconLabelStyle())
                    }
                    .buttonStyle(AccentButtonStyle(prominent: false))
                    .frame(maxWidth: .infinity)
                } else if limit == nil, feed.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
    }

    private func play(_ item: BaseItem) {
        guard let index = feed.items.firstIndex(where: { $0.id == item.id }) else {
            app.play(item)
            return
        }
        // Up next continues down the feed.
        app.play(item, queue: Array(feed.items[(index + 1)...].prefix(50)))
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.title
            configuration.icon
        }
    }
}

struct FeedOrderMenu: View {
    var onChange: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var settings = app.settings
        Menu {
            Picker("Sort By", selection: $settings.feedOrder) {
                ForEach(FeedOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            Picker("Order", selection: $settings.feedOldestFirst) {
                Text("Newest First").tag(false)
                Text("Oldest First").tag(true)
            }
            Divider()
            Toggle("Include Watched Videos", isOn: $settings.feedIncludeWatched)
        } label: {
            Label(app.settings.feedOldestFirst ? "Oldest First" : "Newest First", systemImage: "arrow.up.arrow.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
        }
        .menuStyle(.button)
        .buttonStyle(.menuLabel)
        .fixedSize()
        .onChange(of: app.settings.feedOrder) { onChange() }
        .onChange(of: app.settings.feedOldestFirst) { onChange() }
        .onChange(of: app.settings.feedIncludeWatched) { onChange() }
    }
}

/// Channel avatars to filter the feed: favorites first, each ordered by most recent upload.
struct ChannelStrip: View {
    @Binding var selection: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                AllChannelsTile(isSelected: selection == nil) {
                    selection = nil
                }
                ForEach(app.channels.favoritesFirst) { channel in
                    ChannelTile(channel: channel, size: 64, isSelected: selection == channel.id) {
                        selection = selection == channel.id ? nil : channel.id
                    }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.vertical, 6)
        }
        .scrollClipDisabled()
    }
}

private struct AllChannelsTile: View {
    var isSelected: Bool
    var action: () -> Void
    @Environment(\.palette) private var palette
    /// Only the TV highlights the tile, with focus, like the channel tiles beside it.
    @State private var focused = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isSelected ? palette.onAccent : palette.accent)
                    .frame(width: 64, height: 64)
                    .background(isSelected ? AnyShapeStyle(palette.accent) : AnyShapeStyle(palette.surface), in: Circle())
                    .overlay {
                        // Selected, the tile is filled with the accent color already.
                        Circle().strokeBorder(isSelected ? .white : palette.accent, lineWidth: focused ? 3 : 0)
                    }
                    .scaleEffect(focused ? 1.06 : 1)
                Text("All")
                    .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? palette.accent : palette.secondaryText)
            }
            .frame(width: 80)
        }
        .buttonStyle(.cardFace)
        #if os(tvOS)
        .onHoverOrFocus { focused = $0 }
        .animation(.spring(response: 0.25), value: focused)
        #endif
    }
}

struct VideoGrid: View {
    var items: [BaseItem]
    var showChannel = true
    var onPlay: (BaseItem) -> Void
    var onReachEnd: () -> Void = {}

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 440), spacing: 22, alignment: .top)], alignment: .leading, spacing: 30) {
            ForEach(items) { item in
                VideoCard(item: item, showChannel: showChannel) {
                    onPlay(item)
                }
                .keptFocus(id: item.id)
                .onAppear {
                    if item.id == items.last?.id {
                        onReachEnd()
                    }
                }
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .keepsFocus(among: items.map(\.id))
    }
}
