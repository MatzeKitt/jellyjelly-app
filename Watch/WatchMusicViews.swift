import SwiftUI

/// The user's music playlists, favorites first.
struct PlaylistsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let playlists = app.musicPlaylists.filter(app.isAvailable)
        List {
            ForEach(playlists.favoritesFirst) { playlist in
                NavigationLink(value: WatchPage.collection(playlist)) {
                    ItemRow(title: playlist.displayName, subtitle: playlist.childCount.map { String(localized: "\($0) songs") },
                            artwork: app.artworkURL(of: playlist), systemImage: playlist.isFavorite ? "heart.fill" : nil)
                }
                .downloadSwipe(playlist)
            }
        }
        .overlay {
            if playlists.isEmpty {
                if app.isOffline {
                    LoadFailure()
                } else {
                    EmptyMessage(title: "No Playlists", systemImage: "music.note.list")
                }
            }
        }
        .navigationTitle("Playlists")
        .task(id: app.refreshGeneration) {
            await app.loadPlaylists()
        }
    }
}

/// Albums, artists, or favorite songs of the music libraries, loaded in pages as the list scrolls, which can be
/// searched by dictating or scribbling.
struct ItemsView: View {
    enum Kind: Hashable {
        case albums
        case artists
        case favoriteSongs
        /// The albums of an artist, newest first.
        case artistAlbums(BaseItem)
    }

    var kind: Kind

    @Environment(AppModel.self) private var app
    @Environment(WatchNavigation.self) private var navigation
    @State private var items: [BaseItem] = []
    @State private var isComplete = false
    @State private var isLoading = false
    @State private var failure: String?
    @State private var search = ""
    @State private var loadTask: Task<Void, Never>?

    private static let pageSize = 60

    var body: some View {
        List {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item, at: index)
                    .onAppear {
                        if index == items.count - 1 {
                            loadMore()
                        }
                    }
            }
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .overlay {
            if items.isEmpty, !isLoading {
                if failure != nil || (app.isOffline && search.isEmpty) {
                    LoadFailure(message: failure)
                } else {
                    EmptyMessage(title: search.isEmpty ? emptyTitle : "No Results", systemImage: systemImage)
                }
            }
        }
        .navigationTitle(title)
        .searchable(text: $search)
        .task(id: Reload(search: search, generation: app.refreshGeneration)) {
            // Waits for the end of typing or dictating before asking the server.
            if !search.isEmpty {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else {
                    return
                }
            }
            reload()
        }
    }

    private struct Reload: Equatable {
        var search: String
        var generation: Int
    }

    @ViewBuilder
    private func row(_ item: BaseItem, at index: Int) -> some View {
        switch kind {
        case .albums, .artistAlbums:
            NavigationLink(value: WatchPage.collection(item)) {
                ItemRow(title: item.displayName, subtitle: albumLine(item), artwork: app.artworkURL(of: item))
            }
            .downloadSwipe(item)
        case .artists:
            NavigationLink(value: WatchPage.artist(item)) {
                ItemRow(title: item.displayName, artwork: app.client?.artistImageURL(item.id, width: WatchArtwork.pixels))
            }
        case .favoriteSongs:
            Button {
                app.music.play(items, startingAt: index, shuffle: false)
                navigation.showNowPlaying()
            } label: {
                SongRow(song: item, artwork: app.artworkURL(of: item))
            }
            .disabled(!app.isAvailable(item))
            .downloadSwipe(item)
        }
    }

    private func albumLine(_ album: BaseItem) -> String? {
        if case .artistAlbums = kind {
            return album.productionYear.map(String.init)
        }
        return album.artistLine
    }

    private var title: String {
        switch kind {
        case .albums: String(localized: "Albums")
        case .artists: String(localized: "Artists")
        case .favoriteSongs: String(localized: "Favorite Songs")
        case let .artistAlbums(artist): artist.displayName
        }
    }

    private var emptyTitle: LocalizedStringKey {
        switch kind {
        case .albums, .artistAlbums: "No Albums"
        case .artists: "No Artists"
        case .favoriteSongs: "No Favorite Songs"
        }
    }

    private var systemImage: String {
        switch kind {
        case .albums, .artistAlbums: "square.stack"
        case .artists: "music.mic"
        case .favoriteSongs: "heart"
        }
    }

    private func reload() {
        loadTask?.cancel()
        items = []
        isComplete = false
        failure = nil
        loadTask = Task { await loadPage() }
    }

    private func loadMore() {
        guard !isComplete, !isLoading else {
            return
        }
        loadTask = Task { await loadPage() }
    }

    private func loadPage() async {
        guard let client = app.client else {
            return
        }
        isLoading = true
        defer { isLoading = false }
        var query = ItemQuery()
        query.parentId = app.musicParentId
        query.startIndex = items.count
        query.limit = Self.pageSize
        // The number of songs tells whether all of an album is downloaded.
        query.fields = ["SortName", "ChildCount"]
        query.enableTotalRecordCount = false
        query.searchTerm = search.isEmpty ? nil : search
        do {
            let page: [BaseItem]
            switch kind {
            case .albums:
                query.includeItemTypes = [ItemType.musicAlbum]
                page = try await client.items(query).items
            case let .artistAlbums(artist):
                query.includeItemTypes = [ItemType.musicAlbum]
                query.albumArtistIds = [artist.id]
                query.sortBy = ["ProductionYear", "SortName"]
                query.sortOrder = ["Descending", "Ascending"]
                page = try await client.items(query).items
            case .artists:
                page = try await client.albumArtists(query).items
            case .favoriteSongs:
                query.includeItemTypes = [ItemType.audio]
                query.isFavorite = true
                page = try await client.items(query).items
            }
            guard !Task.isCancelled else {
                return
            }
            items += page
            isComplete = page.count < Self.pageSize
        } catch {
            guard !Task.isCancelled else {
                return
            }
            isComplete = true
            failure = error.localizedDescription
        }
    }
}

/// An album or playlist: play, shuffle, download, and its songs.
struct CollectionView: View {
    var item: BaseItem

    @Environment(AppModel.self) private var app
    @Environment(WatchNavigation.self) private var navigation
    @State private var songs: [BaseItem] = []
    @State private var isLoading = true
    @State private var failure: String?

    var body: some View {
        List {
            Section {
                VStack(spacing: 4) {
                    WatchArtwork(url: app.artworkURL(of: item), size: 80)
                    Text(item.displayName)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    if let artist = item.artistLine {
                        Text(artist)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                HStack {
                    Button {
                        play(shuffle: false)
                    } label: {
                        Image(systemName: "play.fill")
                    }
                    .accessibilityLabel("Play")
                    Button {
                        play(shuffle: true)
                    } label: {
                        Image(systemName: "shuffle")
                    }
                    .accessibilityLabel("Shuffle")
                }
                .buttonStyle(.bordered)
                .disabled(playable.isEmpty)
                .listRowBackground(Color.clear)
                DownloadRow(itemIds: songs.map(\.id)) {
                    app.download(item)
                } remove: {
                    songs.forEach { app.downloads.remove($0.id) }
                }
                .disabled(songs.isEmpty)
            }
            Section {
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    Button {
                        app.music.play(songs, startingAt: index, shuffle: false, from: item)
                        navigation.showNowPlaying()
                    } label: {
                        SongRow(song: song, number: item.isAlbum ? song.indexNumber : nil)
                    }
                    .disabled(!app.isAvailable(song))
                    .downloadSwipe(song)
                }
            }
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            } else if failure != nil {
                LoadFailure(message: failure)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(item.displayName)
        .task(id: app.refreshGeneration) {
            do {
                songs = try await app.songs(of: item)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// The songs that can play: all of them, or the downloaded ones while the server can't be reached.
    private var playable: [BaseItem] {
        songs.filter(app.isAvailable)
    }

    private func play(shuffle: Bool) {
        app.music.play(playable, shuffle: shuffle, from: item)
        navigation.showNowPlaying()
    }
}

/// An artist: plays every song, or shows the albums.
struct ArtistView: View {
    var artist: BaseItem

    @Environment(AppModel.self) private var app
    @Environment(WatchNavigation.self) private var navigation

    var body: some View {
        ItemsView(kind: .artistAlbums(artist))
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        app.playMusic(artist)
                        navigation.showNowPlaying()
                    } label: {
                        Image(systemName: "play.fill")
                    }
                    .accessibilityLabel("Play")
                    Spacer()
                    Button {
                        app.playMusic(artist, shuffle: true)
                        navigation.showNowPlaying()
                    } label: {
                        Image(systemName: "shuffle")
                    }
                    .accessibilityLabel("Shuffle")
                }
            }
    }
}

/// A song in a list: its number or artwork, title, and artist, marked while it plays and once it's downloaded.
struct SongRow: View {
    var song: BaseItem
    var number: Int?
    var artwork: URL?

    @Environment(AppModel.self) private var app

    var body: some View {
        let isCurrent = app.music.current?.id == song.id
        HStack(spacing: 8) {
            if let artwork {
                WatchArtwork(url: artwork, size: 30)
            } else if isCurrent {
                Image(systemName: "waveform")
                    .foregroundStyle(.tint)
                    .symbolEffect(.variableColor.iterative, isActive: app.music.isPlaying)
                    .frame(width: 20)
            } else if let number {
                Text("\(number)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(song.displayName)
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                if let artist = song.artistLine {
                    Text(artist)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if app.downloads.status(of: song.id) == .completed {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Downloaded")
            }
        }
    }
}
