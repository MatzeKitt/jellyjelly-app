import SwiftUI

/// The pages of the watch app.
enum WatchPage: Hashable {
    case nowPlaying
    case playlists
    case albums
    case artists
    case favoriteSongs
    /// An album or playlist.
    case collection(BaseItem)
    case artist(BaseItem)
    /// A library of the type "Books".
    case audiobooks(BaseItem)
    /// An audiobook, given by one of its files or by the folder of a book made of several files.
    case audiobook(BaseItem)
    case downloads
    case settings
}

/// The navigation of the watch app, which pages use to show Now Playing once something starts playing.
@MainActor
@Observable
final class WatchNavigation {
    var path = NavigationPath()

    func showNowPlaying() {
        path.append(WatchPage.nowPlaying)
    }
}

struct WatchHomeView: View {
    @Environment(AppModel.self) private var app
    @State private var navigation = WatchNavigation()
    @State private var books: [Audiobook] = []

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack(path: $navigation.path) {
            List {
                if app.isOffline {
                    Label("Offline", systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                if let current = app.music.current {
                    Section {
                        NavigationLink(value: WatchPage.nowPlaying) {
                            NowPlayingRow(item: current)
                        }
                    }
                }
                continueSection
                if app.hasMusic {
                    Section("Music") {
                        NavigationLink(value: WatchPage.playlists) {
                            Label("Playlists", systemImage: "music.note.list")
                        }
                        NavigationLink(value: WatchPage.albums) {
                            Label("Albums", systemImage: "square.stack")
                        }
                        NavigationLink(value: WatchPage.artists) {
                            Label("Artists", systemImage: "music.mic")
                        }
                        NavigationLink(value: WatchPage.favoriteSongs) {
                            Label("Favorite Songs", systemImage: "heart")
                        }
                    }
                }
                if app.hasAudiobooks {
                    Section("Audiobooks") {
                        ForEach(app.audiobookLibraries) { library in
                            NavigationLink(value: WatchPage.audiobooks(library)) {
                                Label(app.audiobookLibraries.count > 1 ? library.displayName : String(localized: "All Audiobooks"),
                                      systemImage: "books.vertical")
                            }
                        }
                    }
                }
                Section {
                    NavigationLink(value: WatchPage.downloads) {
                        Label("Downloads", systemImage: "arrow.down.circle")
                    }
                    NavigationLink(value: WatchPage.settings) {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            .navigationTitle("JellyJelly")
            .navigationDestination(for: WatchPage.self) { page in
                destination(page)
            }
            .toolbar {
                if app.music.current != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            navigation.showNowPlaying()
                        } label: {
                            Image(systemName: app.music.isPlaying ? "waveform" : "play.fill")
                                .symbolEffect(.variableColor.iterative, isActive: app.music.isPlaying)
                                // The button is filled with the tint.
                                .foregroundStyle(app.settings.theme.palette.onAccent)
                        }
                        .accessibilityLabel("Now Playing")
                    }
                }
            }
        }
        .environment(navigation)
        .task(id: [app.refreshGeneration, app.audiobookLibraries.count]) {
            books = await app.audiobooksInProgress(limit: 3)
        }
        .onChange(of: app.music.book?.id) {
            // A book started or finished moves in Continue.
            Task {
                books = await app.audiobooksInProgress(limit: 3)
            }
        }
    }

    /// Albums, playlists, and audiobooks to continue, the one played last first.
    @ViewBuilder
    private var continueSection: some View {
        let music = app.music.continueList.entries.prefix(3)
        if !music.isEmpty || !books.isEmpty {
            Section("Continue") {
                ForEach(books) { book in
                    Button {
                        // Resolved again, with the chapters of the files.
                        app.playAudiobook(book.item)
                        navigation.showNowPlaying()
                    } label: {
                        ItemRow(title: book.title, subtitle: book.author, artwork: app.coverURL(of: book, width: WatchArtwork.pixels),
                                progress: book.progress)
                    }
                }
                ForEach(music) { entry in
                    Button {
                        app.continueMusic(entry)
                        navigation.showNowPlaying()
                    } label: {
                        ItemRow(title: entry.item.displayName, subtitle: entry.songName, artwork: app.artworkURL(of: entry.item))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func destination(_ page: WatchPage) -> some View {
        switch page {
        case .nowPlaying: WatchNowPlayingView()
        case .playlists: PlaylistsView()
        case .albums: ItemsView(kind: .albums)
        case .artists: ItemsView(kind: .artists)
        case .favoriteSongs: ItemsView(kind: .favoriteSongs)
        case let .collection(item): CollectionView(item: item)
        case let .artist(artist): ArtistView(artist: artist)
        case let .audiobooks(library): AudiobooksView(library: library)
        case let .audiobook(seed): AudiobookView(seed: seed)
        case .downloads: WatchDownloadsView()
        case .settings: WatchSettingsView()
        }
    }
}

/// What plays, for the top of the home page.
private struct NowPlayingRow: View {
    var item: BaseItem

    @Environment(AppModel.self) private var app

    var body: some View {
        let music = app.music
        HStack(spacing: 8) {
            WatchArtwork(url: music.book.flatMap { app.coverURL(of: $0, width: WatchArtwork.pixels) } ?? app.artworkURL(of: item))
            VStack(alignment: .leading, spacing: 1) {
                Text(music.book?.title ?? item.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text((music.book.map { music.currentChapter?.title ?? $0.author } ?? item.artistLine) ?? "")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: music.isPlaying ? "waveform" : "pause.fill")
                .foregroundStyle(.tint)
                .symbolEffect(.variableColor.iterative, isActive: music.isPlaying)
        }
    }
}
