import SwiftUI

/// A YouTube channel (a Jellyfin series): banner, avatar, and its uploads as a video grid.
struct ChannelView: View {
    @State var channel: BaseItem

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var videos: [BaseItem] = []
    @State private var total = 0
    @State private var unwatchedOnly = false
    @State private var oldestFirst = false
    @State private var filterText = ""
    @State private var showsFilter = false
    @State private var loading = false
    /// The query the videos were loaded with.
    @State private var loadedQueryKey: String?

    init(channel: BaseItem) {
        _channel = State(initialValue: channel)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                banner
                header
                controls
                if videos.isEmpty && !loading {
                    if searchTerm != nil {
                        EmptyStateView(systemImage: "line.3.horizontal.decrease", title: String(localized: "Nothing to show"), message: String(localized: "Try a different filter."))
                            .frame(height: 260)
                    } else {
                        EmptyStateView(systemImage: "play.slash", title: unwatchedOnly ? String(localized: "All caught up") : String(localized: "No videos"),
                                       message: unwatchedOnly ? String(localized: "You've watched everything from this channel.") : nil)
                            .frame(height: 260)
                    }
                } else {
                    VideoGrid(items: videos, showChannel: false) { video in
                        let index = videos.firstIndex { $0.id == video.id } ?? 0
                        app.play(video, queue: Array(videos[(index + 1)...].prefix(50)))
                    } onReachEnd: {
                        Task { await load(reset: false) }
                    }
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.bottom, 60)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: .top)
        .filterBar(text: $filterText, isPresented: $showsFilter)
        .pullToRefresh {
            await load(reset: true)
        }
        .task(id: "\(queryKey)|\(app.refreshGeneration)") {
            await load(reset: true)
        }
        .task(id: channel.id) {
            if let full = try? await app.client?.item(channel.id) {
                channel = full
            }
        }
        .onChange(of: app.lastChange) { _, change in
            videos.apply(change)
            if unwatchedOnly, let change, change.userData?.played == true {
                videos.removeAll { $0.id == change.itemId }
            }
            if let change, change.itemId == channel.id, let data = change.userData {
                channel.userData = data
            }
        }
    }

    private var banner: some View {
        ZStack {
            if let url = app.client?.backdropURL(channel, width: 2560) {
                GeometryReader { proxy in
                    RemoteImage(url: url)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
            } else {
                // No banner: a blurred, enlarged avatar makes a soft color field.
                GeometryReader { proxy in
                    RemoteImage(url: app.client?.avatarURL(channel, width: 200)) { palette.surface }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .blur(radius: 60)
                        .opacity(0.7)
                        .clipped()
                }
            }
            LinearGradient(colors: [.clear, palette.backgroundTop], startPoint: .center, endPoint: .bottom)
        }
        .frame(height: Metrics.compact(260, phone: 200))
        .clipped()
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Metrics.compact(24, phone: 16)) {
            ChannelAvatar(url: app.client?.avatarURL(channel, width: 300), name: channel.name, size: Metrics.compact(120, phone: 84))
                .overlay(Circle().strokeBorder(palette.backgroundTop, lineWidth: 4))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
            VStack(alignment: .leading, spacing: 8) {
                Text(channel.displayName)
                    .font(.system(size: Metrics.compact(34, phone: 26), weight: .heavy))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 12) {
                    if let count = channel.recursiveItemCount {
                        Text("\(count) videos")
                    }
                    if channel.unplayedCount > 0 {
                        Text("\(channel.unplayedCount) unwatched")
                            .foregroundStyle(palette.accent)
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.secondaryText)
                if let overview = channel.overview, !overview.isEmpty {
                    ExpandableText(text: overview, lines: 2)
                        .frame(maxWidth: 760, alignment: .leading)
                }
            }
            Spacer()
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, Metrics.compact(-80, phone: -60))
    }

    @ViewBuilder
    private var controls: some View {
        if Metrics.isPhone {
            // The buttons and the filters each get lines of their own instead of scrolling sideways.
            VStack(alignment: .leading, spacing: 16) {
                ActionRows {
                    playButton
                } secondary: {
                    itemButtons
                }
                HStack(spacing: 10) {
                    filters
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        } else {
            ControlRow {
                playButton
                itemButtons
                Spacer()
                filters
                // The iPad has a button among the channel's buttons instead.
                if !Metrics.filtersWithButton {
                    FilterField(text: $filterText)
                }
            }
        }
    }

    private var playButton: some View {
        Button {
            app.play(channel)
        } label: {
            Label("Play Oldest Unwatched", systemImage: "play.fill")
        }
        .buttonStyle(AccentButtonStyle())
    }

    @ViewBuilder
    private var itemButtons: some View {
        Button {
            app.togglePlayed(channel)
        } label: {
            Label(channel.isPlayed ? "Mark All Unwatched" : "Mark All Watched", systemImage: "checkmark.circle")
        }
        .buttonStyle(AccentButtonStyle(prominent: false))

        Button {
            app.toggleFavorite(channel)
        } label: {
            Image(systemName: channel.isFavorite ? "heart.fill" : "heart")
        }
        .buttonStyle(CircleIconButtonStyle(size: 42, active: channel.isFavorite))

        ContainerDownloadButton(container: channel, title: String(localized: "Download"))

        if Metrics.filtersWithButton {
            FilterButton(isPresented: $showsFilter, isActive: !filterText.isEmpty)
        }
    }

    @ViewBuilder
    private var filters: some View {
        Button {
            unwatchedOnly.toggle()
        } label: {
            FilterChip(title: String(localized: "Unwatched"), systemImage: "eye.slash", active: unwatchedOnly)
        }
        .buttonStyle(.appPlain)

        Button {
            oldestFirst.toggle()
        } label: {
            FilterChip(title: oldestFirst ? String(localized: "Oldest First") : String(localized: "Newest First"), systemImage: "arrow.up.arrow.down", active: false)
        }
        .buttonStyle(.appPlain)
    }

    /// What the videos are fetched by. Unchanged on a refresh, which then keeps the page as long as it was.
    private var queryKey: String {
        "\(unwatchedOnly)|\(oldestFirst)|\(searchTerm ?? "")"
    }

    /// What the server searches the videos' titles for, from two characters on, like in the library.
    private var searchTerm: String? {
        let term = filterText.trimmingCharacters(in: .whitespaces)
        return term.count >= 2 ? term : nil
    }

    private static let pageSize = 60

    private func load(reset: Bool) async {
        guard let client = app.client, reset || (!loading && videos.count < total) else {
            return
        }
        loading = true
        defer { loading = false }
        let key = queryKey
        var query = ItemQuery()
        query.parentId = channel.id
        query.includeItemTypes = [ItemType.episode, ItemType.video]
        query.sortBy = app.settings.feedOrder.sortBy
        query.sortOrder = Array(repeating: oldestFirst ? "Ascending" : "Descending", count: query.sortBy.count)
        query.isPlayed = unwatchedOnly ? false : nil
        query.searchTerm = searchTerm
        query.startIndex = reset ? 0 : videos.count
        // A refresh fetches as many videos as were loaded, so the page keeps its length and scroll position.
        query.limit = reset && key == loadedQueryKey ? max(videos.count, Self.pageSize) : Self.pageSize
        query.fields = ["Overview", "PrimaryImageAspectRatio", "DateCreated"]
        guard let response = try? await client.items(query) else {
            return
        }
        if reset {
            loadedQueryKey = key
        }
        videos = reset ? response.items : videos + response.items
        total = response.totalRecordCount ?? videos.count
    }
}
