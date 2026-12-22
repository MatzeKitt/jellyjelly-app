import SwiftUI

struct ArtistView: View {
    @State var artist: BaseItem

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var topSongs: [BaseItem] = []
    @State private var albums: [BaseItem] = []
    @State private var appearsOn: [BaseItem] = []
    @State private var loaded = false
    @State private var filterText = ""
    @State private var showsFilter = false

    init(artist: BaseItem) {
        _artist = State(initialValue: artist)
    }

    var body: some View {
        let term = FilterTerm(filterText)
        let shownSongs = topSongs.filter(term.matches)
        let shownAlbums = albums.filter(term.matches)
        let shownAppearsOn = appearsOn.filter(term.matches)
        let hasContent = !topSongs.isEmpty || !albums.isEmpty || !appearsOn.isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                MusicHeader(kind: String(localized: "Artist"), title: artist.displayName,
                            artworkURL: app.client.map { $0.posterURL(artist, width: 600) ?? $0.artistImageURL(artist.id, width: 600) },
                            round: true, details: details) {
                    Button {
                        app.playMusic(artist)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(AccentButtonStyle())

                    Button {
                        app.playMusic(artist, shuffle: true)
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                    }
                    .buttonStyle(AccentButtonStyle(prominent: false))

                    Button {
                        app.startInstantMix(artist)
                    } label: {
                        Label("Instant Mix", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .buttonStyle(AccentButtonStyle(prominent: false))
                } secondaryActions: {
                    Button {
                        app.toggleFavorite(artist)
                    } label: {
                        Image(systemName: artist.isFavorite ? "heart.fill" : "heart")
                    }
                    .buttonStyle(CircleIconButtonStyle(size: 42, active: artist.isFavorite))
                    .help(artist.isFavorite ? "Remove from Favorites" : "Add to Favorites")

                    if Metrics.filtersWithButton {
                        FilterButton(isPresented: $showsFilter, isActive: !filterText.isEmpty)
                    }
                }

                if let overview = artist.overview, !overview.isEmpty {
                    ExpandableText(text: overview, lines: 3)
                        .frame(maxWidth: 820, alignment: .leading)
                        .padding(.horizontal, Metrics.pagePadding)
                }

                if !loaded {
                    LoadingView().frame(height: 240)
                } else if hasContent {
                    if !Metrics.filtersWithButton {
                        FilterRow(text: $filterText)
                            .padding(.horizontal, Metrics.pagePadding)
                            .padding(.bottom, -12)
                    }
                    if shownSongs.isEmpty, shownAlbums.isEmpty, shownAppearsOn.isEmpty {
                        EmptyStateView(systemImage: "line.3.horizontal.decrease", title: String(localized: "Nothing to show"), message: String(localized: "Try a different filter."))
                            .frame(height: 240)
                    }
                }

                if !shownSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: String(localized: "Top Songs"))
                            .padding(.horizontal, Metrics.pagePadding)
                        VStack(spacing: 2) {
                            // Each song keeps its rank, and the top songs play from there.
                            ForEach(Array(topSongs.enumerated()).filter { term.matches($0.element) }, id: \.element.id) { index, song in
                                TrackRow(item: song, number: index + 1, showsArtwork: true, showsArtist: false, showsAlbum: true) {
                                    app.music.play(topSongs, startingAt: index)
                                }
                            }
                        }
                        .padding(.horizontal, Metrics.pagePadding - 12)
                    }
                }

                if !shownAlbums.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader(title: String(localized: "Albums"), subtitle: "\(shownAlbums.count)")
                            .padding(.horizontal, Metrics.pagePadding)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.compact(170, phone: 145), maximum: 200), spacing: Metrics.compact(22, phone: 12), alignment: .top)], alignment: .leading, spacing: 26) {
                            ForEach(shownAlbums) { album in
                                MusicCard(item: album, width: Metrics.compact(170, phone: 145), subtitle: album.productionYear.map(String.init) ?? "")
                            }
                        }
                        .padding(.horizontal, Metrics.pagePadding)
                    }
                }

                if !shownAppearsOn.isEmpty {
                    Shelf(title: String(localized: "Appears On")) {
                        ForEach(shownAppearsOn) { album in
                            MusicCard(item: album)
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
            await load()
        }
        .task(id: app.refreshGeneration) {
            await load()
        }
        .onChange(of: app.lastChange) { _, change in
            if let change, change.itemId == artist.id, let data = change.userData {
                artist.userData = data
            }
            topSongs.apply(change)
            albums.apply(change)
            appearsOn.apply(change)
        }
    }

    private var details: [String] {
        var values: [String] = []
        if !albums.isEmpty {
            values.append(albums.count == 1 ? String(localized: "1 album") : String(localized: "\(albums.count) albums"))
        }
        if let genres = artist.genres, !genres.isEmpty {
            values.append(genres.prefix(3).joined(separator: ", "))
        }
        return values
    }

    private func load() async {
        guard let client = app.client else {
            return
        }
        if let full = try? await client.item(artist.id) {
            artist = full
        }
        async let own = client.items(albumQuery(albumArtist: true))
        async let featured = client.items(albumQuery(albumArtist: false))
        async let popular = client.items(topSongsQuery)
        albums = (try? await own.items) ?? []
        let ownIds = Set(albums.map(\.id))
        appearsOn = ((try? await featured.items) ?? []).filter { !ownIds.contains($0.id) }
        topSongs = (try? await popular.items) ?? []
        loaded = true
    }

    private func albumQuery(albumArtist: Bool) -> ItemQuery {
        var query = ItemQuery()
        if albumArtist {
            query.albumArtistIds = [artist.id]
        } else {
            query.artistIds = [artist.id]
        }
        query.includeItemTypes = [ItemType.musicAlbum]
        query.sortBy = ["ProductionYear", "PremiereDate", "SortName"]
        query.sortOrder = ["Descending", "Descending", "Ascending"]
        query.enableTotalRecordCount = false
        return query
    }

    /// Jellyfin has no charts, so the most played songs stand in for the top songs.
    private var topSongsQuery: ItemQuery {
        var query = ItemQuery()
        query.artistIds = [artist.id]
        query.includeItemTypes = [ItemType.audio]
        query.sortBy = ["PlayCount", "CommunityRating", "SortName"]
        query.sortOrder = ["Descending", "Descending", "Ascending"]
        query.limit = 10
        query.enableTotalRecordCount = false
        return query
    }
}
