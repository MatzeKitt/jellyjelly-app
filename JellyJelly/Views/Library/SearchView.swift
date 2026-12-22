import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    @State private var query = ""
    @State private var results: [BaseItem] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    private func group(_ predicate: (BaseItem) -> Bool) -> [BaseItem] {
        results.filter(predicate)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: String(localized: "Search"))
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(palette.accent)
                        PlainTextField(app.hasMusic ? "Videos, channels, movies, shows, music…" : "Videos, channels, movies, shows…", text: $query)
                            .font(.system(size: 20, weight: .medium))
                            .focused($focused)
                        if searching {
                            ProgressView().controlSize(.small)
                        } else if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.tertiaryText)
                            }
                            .buttonStyle(.appPlain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 54)
                    .background(palette.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.accent.opacity(focused ? 0.7 : 0.1), lineWidth: 1.5))
                    .padding(.horizontal, Metrics.pagePadding)
                }

                let channels = group { $0.isSeries && app.isYouTube($0) }
                if !channels.isEmpty {
                    Shelf(title: String(localized: "Channels")) {
                        ForEach(channels) { channel in
                            ChannelTile(channel: channel, size: 96) { app.open(channel) }
                        }
                    }
                }

                let videos = group { $0.isEpisode && app.isYouTube($0) }
                if !videos.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader(title: String(localized: "Videos")).padding(.horizontal, Metrics.pagePadding)
                        VideoGrid(items: videos) { app.play($0) }
                    }
                }

                let movies = group { $0.isMovie }
                if !movies.isEmpty {
                    Shelf(title: String(localized: "Movies")) {
                        ForEach(movies) { item in PosterCard(item: item) { app.open(item) } }
                    }
                }

                let shows = group { $0.isSeries && !app.isYouTube($0) }
                if !shows.isEmpty {
                    Shelf(title: String(localized: "Shows")) {
                        ForEach(shows) { item in PosterCard(item: item) { app.open(item) } }
                    }
                }

                let episodes = group { ($0.isEpisode || $0.type == ItemType.video) && !app.isYouTube($0) }
                if !episodes.isEmpty {
                    Shelf(title: String(localized: "Episodes")) {
                        ForEach(episodes) { item in LandscapeCard(item: item) { app.open(item) } }
                    }
                }

                MusicResults(items: results)

                AudiobookResults(items: results)

                if !query.isEmpty, !searching, results.isEmpty {
                    EmptyStateView(systemImage: "magnifyingglass", title: String(localized: "No results"), message: String(localized: "Nothing matches “\(query)”."))
                        .frame(height: 300)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: .top)
        .pullToRefresh {
            await search()
        }
        .onAppear { focused = true }
        .task(id: query) {
            await search()
        }
        .onChange(of: app.lastChange) { _, change in
            results.apply(change)
        }
    }

    private func search() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard term.count >= 2, let client = app.client else {
            results = []
            return
        }
        // Debounce typing.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else {
            return
        }
        searching = true
        defer { searching = false }
        var query = ItemQuery()
        query.searchTerm = term
        query.includeItemTypes = [ItemType.movie, ItemType.series, ItemType.episode, ItemType.video]
        if app.hasMusic {
            query.includeItemTypes += [ItemType.musicArtist, ItemType.musicAlbum, ItemType.audio, ItemType.playlist]
        }
        if app.hasAudiobooks {
            query.includeItemTypes.append(ItemType.audioBook)
            query.fields.append("ParentId")
        }
        query.sortBy = ["SortName"]
        query.limit = 120
        query.enableTotalRecordCount = false
        if let response = try? await client.items(query), !Task.isCancelled {
            results = response.items
        }
    }
}

struct FavoritesView: View {
    @Environment(AppModel.self) private var app

    @State private var items: [BaseItem] = []
    @State private var loaded = false
    @State private var filterText = ""
    @State private var showsFilter = false

    var body: some View {
        let shown = items.filter(FilterTerm(filterText).matches)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: String(localized: "Favorites")) {
                        if Metrics.filtersWithButton, !items.isEmpty {
                            FilterButton(isPresented: $showsFilter, isActive: !filterText.isEmpty)
                        }
                    }
                    if !items.isEmpty, !Metrics.filtersWithButton {
                        FilterRow(text: $filterText)
                            .padding(.horizontal, Metrics.pagePadding)
                    }
                }

                let channels = shown.filter { $0.isSeries && app.isYouTube($0) }
                if !channels.isEmpty {
                    Shelf(title: String(localized: "Channels")) {
                        ForEach(channels) { channel in
                            ChannelTile(channel: channel, size: 96) { app.open(channel) }
                        }
                    }
                }
                let videos = shown.filter { $0.isEpisode && app.isYouTube($0) }
                if !videos.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader(title: String(localized: "Videos")).padding(.horizontal, Metrics.pagePadding)
                        VideoGrid(items: videos) { app.play($0) }
                    }
                }
                let movies = shown.filter(\.isMovie)
                if !movies.isEmpty {
                    Shelf(title: String(localized: "Movies")) {
                        ForEach(movies) { item in PosterCard(item: item) { app.open(item) } }
                    }
                }
                let shows = shown.filter { $0.isSeries && !app.isYouTube($0) }
                if !shows.isEmpty {
                    Shelf(title: String(localized: "Shows")) {
                        ForEach(shows) { item in PosterCard(item: item) { app.open(item) } }
                    }
                }
                let episodes = shown.filter { ($0.isEpisode || $0.type == ItemType.video) && !app.isYouTube($0) }
                if !episodes.isEmpty {
                    Shelf(title: String(localized: "Episodes")) {
                        ForEach(episodes) { item in LandscapeCard(item: item) { app.open(item) } }
                    }
                }
                MusicResults(items: shown)
                AudiobookResults(items: shown)
                if shown.isEmpty, !items.isEmpty {
                    EmptyStateView(systemImage: "line.3.horizontal.decrease", title: String(localized: "Nothing to show"), message: String(localized: "Try a different filter."))
                        .frame(height: 400)
                }
                if loaded && items.isEmpty {
                    EmptyStateView(systemImage: "heart", title: String(localized: "No favorites yet"),
                                   message: platformText(mac: String(localized: "Right-click any video, channel, movie, or show and choose “Add to Favorites”."), touch: String(localized: "Touch and hold any video, channel, movie, or show and choose “Add to Favorites”.")))
                        .frame(height: 400)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: .top)
        .filterBar(text: $filterText, isPresented: $showsFilter)
        .pullToRefresh {
            await load()
        }
        .task(id: app.refreshGeneration) {
            await load()
        }
        .onChange(of: app.lastChange) { _, change in
            items.apply(change)
            if let change, change.userData?.isFavorite == false {
                items.removeAll { $0.id == change.itemId }
            }
        }
    }

    private func load() async {
        guard let client = app.client else {
            return
        }
        var query = ItemQuery()
        query.isFavorite = true
        query.includeItemTypes = [ItemType.movie, ItemType.series, ItemType.episode, ItemType.video]
        if app.hasMusic {
            query.includeItemTypes += [ItemType.musicArtist, ItemType.musicAlbum, ItemType.audio, ItemType.playlist]
        }
        if app.hasAudiobooks {
            query.includeItemTypes.append(ItemType.audioBook)
            query.fields.append("ParentId")
        }
        query.sortBy = ["SortName"]
        query.limit = 500
        items = (try? await client.items(query).items) ?? []
        loaded = true
    }
}

/// Artists, albums, songs, and playlists among search results or favorites.
private struct MusicResults: View {
    var items: [BaseItem]
    @Environment(AppModel.self) private var app

    var body: some View {
        let artists = items.filter(\.isArtist)
        if !artists.isEmpty {
            Shelf(title: String(localized: "Artists")) {
                ForEach(artists) { artist in
                    ArtistCard(artist: artist, size: 120)
                }
            }
        }
        let albums = items.filter(\.isAlbum)
        if !albums.isEmpty {
            Shelf(title: String(localized: "Albums")) {
                ForEach(albums) { album in
                    MusicCard(item: album)
                }
            }
        }
        let songs = Array(items.filter(\.isAudio).prefix(30))
        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: String(localized: "Songs")).padding(.horizontal, Metrics.pagePadding)
                VStack(spacing: 2) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        TrackRow(item: song, showsArtwork: true, showsAlbum: true) {
                            app.music.play(songs, startingAt: index)
                        }
                    }
                }
                .padding(.horizontal, Metrics.pagePadding - 12)
            }
        }
        let playlists = items.filter { $0.isPlaylist && $0.isMusic }
        if !playlists.isEmpty {
            Shelf(title: String(localized: "Playlists")) {
                ForEach(playlists) { playlist in
                    MusicCard(item: playlist)
                }
            }
        }
    }
}

/// Audiobooks among search results or favorites, one card per book even when several of its files match.
private struct AudiobookResults: View {
    var items: [BaseItem]

    var body: some View {
        let books = Audiobook.books(from: items)
        if !books.isEmpty {
            Shelf(title: String(localized: "Audiobooks")) {
                ForEach(books) { book in
                    BookCard(book: book, width: 150)
                }
            }
        }
    }
}
