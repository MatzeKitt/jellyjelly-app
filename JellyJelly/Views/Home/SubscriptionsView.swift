import SwiftUI

/// The complete subscription feed with infinite scrolling.
struct SubscriptionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    @State private var feed = FeedModel(pageSize: 60)
    @State private var inProgress: [BaseItem] = []
    @State private var recentlyWatched: [BaseItem] = []
    @State private var filterText = ""
    @State private var showsFilter = false

    var body: some View {
        // The feed is searched on the server, as it loads in pages; the shelves are filtered here.
        let term = FilterTerm(filterText)
        let keepWatching = inProgress.filter(term.matches)
        let watched = recentlyWatched.filter(term.matches)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: String(localized: "Subscriptions"), subtitle: String(localized: "\(app.channels.count) channels")) {
                        if Metrics.filtersWithButton {
                            FilterButton(isPresented: $showsFilter, isActive: !filterText.isEmpty)
                        }
                    }
                    if !Metrics.filtersWithButton {
                        FilterRow(text: $filterText)
                            .padding(.horizontal, Metrics.pagePadding)
                    }
                }

                if !keepWatching.isEmpty {
                    Shelf(title: String(localized: "Keep Watching")) {
                        ForEach(keepWatching) { item in
                            LandscapeCard(item: item, width: 300) {
                                app.play(item)
                            }
                            .keptFocus(id: item.id)
                        }
                    }
                    .keepsFocus(among: keepWatching.map(\.id))
                }

                FeedSection(feed: feed, limit: nil)

                if !watched.isEmpty {
                    Shelf(title: String(localized: "Recently Watched")) {
                        ForEach(watched) { item in
                            LandscapeCard(item: item, width: 300) {
                                app.play(item)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: .top)
        .filterBar(text: $filterText, isPresented: $showsFilter)
        .pullToRefresh {
            await app.loadChannels()
            await load()
        }
        .task(id: app.refreshGeneration) {
            await load()
        }
        .task(id: filterText) {
            let term = filterText.trimmingCharacters(in: .whitespaces)
            // From two characters on, like in the library.
            let searchTerm = term.count >= 2 ? term : nil
            guard searchTerm != feed.searchTerm else {
                return
            }
            // Waits for a pause in typing, so not every keystroke reloads the feed.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else {
                return
            }
            feed.searchTerm = searchTerm
            await feed.reload(app)
        }
        .onChange(of: app.lastChange) { _, change in
            feed.apply(change, includeWatched: app.settings.feedIncludeWatched)
            inProgress.apply(change)
            recentlyWatched.apply(change)
        }
    }

    private func load() async {
        guard let client = app.client else {
            return
        }
        await feed.reload(app, keepCount: feed.hasLoaded)
        var resume: [BaseItem] = []
        for library in app.youTubeLibraries {
            resume += (try? await client.resumeItems(limit: 20, parentId: library.id)) ?? []
        }
        inProgress = resume
        recentlyWatched = await loadRecentlyWatched(client)
    }

    /// The videos played last across all YouTube libraries, whether finished or not.
    private func loadRecentlyWatched(_ client: JellyfinClient) async -> [BaseItem] {
        var query = ItemQuery()
        query.includeItemTypes = [ItemType.episode, ItemType.video]
        query.sortBy = ["DatePlayed"]
        query.sortOrder = ["Descending"]
        query.limit = 20
        query.enableTotalRecordCount = false
        var items: [BaseItem] = []
        // `parentId` takes a single ID, so several libraries are fetched and merged.
        for library in app.youTubeLibraries {
            query.parentId = library.id
            items += (try? await client.items(query).items) ?? []
        }
        // Videos never played sort last and only show up where fewer than 20 videos were played.
        return Array(items
            .filter { $0.userData?.lastPlayedDate != nil }
            .sorted { ($0.userData?.lastPlayedDate ?? .distantPast) > ($1.userData?.lastPlayedDate ?? .distantPast) }
            .prefix(20))
    }
}

/// A page's title, with an optional button at its trailing edge, like the iPhone's filter.
struct PageTitle<Accessory: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 12) {
                Text(title)
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundStyle(palette.text)
                Spacer(minLength: 0)
                accessory
            }
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .pageTopPadding(52)
    }
}

extension PageTitle where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) {
            EmptyView()
        }
    }
}
