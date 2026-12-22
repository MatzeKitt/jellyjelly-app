import SwiftUI

/// Square artwork with rounded corners.
struct WatchArtwork: View {
    var url: URL?
    var size: CGFloat = 36

    /// The width artwork is requested in, enough for the largest size on the watch's screen.
    static let pixels = 240

    var body: some View {
        RemoteImage(url: url) {
            ZStack {
                Color.white.opacity(0.1)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
    }
}

/// A row with artwork, a title, a line below it, and how far it was played.
struct ItemRow: View {
    var title: String
    var subtitle: String?
    var artwork: URL?
    var progress: Double?
    var systemImage: String?

    var body: some View {
        HStack(spacing: 8) {
            WatchArtwork(url: artwork)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let progress {
                    ProgressView(value: progress)
                        .tint(.accentColor)
                }
            }
            Spacer(minLength: 0)
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A message for a page with nothing to show.
struct EmptyMessage: View {
    var title: LocalizedStringKey
    var systemImage: String
    var message: String?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message {
                Text(message)
            }
        }
    }
}

/// Takes the place of a page that couldn't load. While the server can't be reached, that's a page that was never
/// saved, so it points to the downloads instead, like on the other devices.
struct LoadFailure: View {
    var message: String?

    @Environment(AppModel.self) private var app

    var body: some View {
        if app.isOffline {
            EmptyMessage(title: "The server can't be reached", systemImage: "wifi.slash",
                         message: String(localized: "There's nothing saved for this page yet. Everything you downloaded is in Downloads."))
        } else {
            EmptyMessage(title: "Couldn't Load", systemImage: "exclamationmark.triangle", message: message)
        }
    }
}

/// Downloads every file of an album, playlist, or audiobook, shows how far they are, and removes them again.
struct DownloadRow: View {
    /// The files, as far as they're known.
    var itemIds: [String]
    var download: () -> Void
    var remove: () -> Void

    @Environment(AppModel.self) private var app
    @State private var confirmsRemoval = false

    var body: some View {
        let downloads = app.downloads
        let statuses = itemIds.map { downloads.status(of: $0) }
        let completed = statuses.filter { $0 == .completed }.count
        let pending = statuses.filter { $0 == .queued || $0 == .downloading }.count
        let failed = statuses.contains { if case .failed = $0 { true } else { false } }
        Group {
            if !itemIds.isEmpty, completed == itemIds.count {
                Button {
                    confirmsRemoval = true
                } label: {
                    Label("Downloaded", systemImage: "checkmark.circle.fill")
                }
            } else if pending > 0 {
                Button {
                    confirmsRemoval = true
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(itemIds.count > 1 ? String(localized: "Downloading (\(completed) of \(itemIds.count))") : String(localized: "Downloading"),
                              systemImage: "arrow.down.circle")
                        ProgressView(value: downloads.transfer(of: itemIds).fraction)
                    }
                }
            } else {
                Button(action: download) {
                    Label(failed ? String(localized: "Try Again") : String(localized: "Download"),
                          systemImage: failed ? "exclamationmark.arrow.circlepath" : "arrow.down.circle")
                }
                .disabled(app.isOffline)
            }
        }
        .confirmationDialog(pending > 0 ? "Cancel the download?" : "Remove the download?", isPresented: $confirmsRemoval) {
            Button(pending > 0 ? "Cancel Download" : "Remove Download", role: .destructive, action: remove)
        }
    }
}

extension AppModel {
    /// Square artwork for a song, album, or playlist: the downloaded copy first, so it shows offline.
    func artworkURL(of item: BaseItem) -> URL? {
        if let local = downloads.imageURL(for: item.id, "cover") {
            return local
        }
        // An album's cover comes with each of its downloaded songs.
        if item.isAlbum, let local = downloads.records(in: item).lazy.compactMap({ self.downloads.imageURL(for: $0.id, "cover") }).first {
            return local
        }
        return client?.coverURL(item, width: WatchArtwork.pixels)
    }
}

// MARK: - Swiping to download

/// Where the downloads of an item's files stand, for the action of swiping its row.
private enum DownloadSwipeState {
    case notDownloaded
    case downloading
    case downloaded

    /// - Parameter expectedCount: How many files the item has, if more than are known to the downloads.
    @MainActor
    init(_ itemIds: [String], expectedCount: Int?, downloads: DownloadManager) {
        let statuses = itemIds.map { downloads.status(of: $0) }
        let completed = statuses.filter { $0 == .completed }.count
        let total = max(expectedCount ?? 0, itemIds.count)
        if statuses.contains(where: { $0 == .queued || $0 == .downloading }) {
            self = .downloading
        } else if total > 0, completed >= total {
            self = .downloaded
        } else {
            self = .notDownloaded
        }
    }
}

/// Swiping a row to the left downloads its item, cancels the download while it runs, or removes it.
private struct DownloadSwipe: ViewModifier {
    var itemIds: [String]
    var expectedCount: Int?
    var download: () -> Void

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        let downloads = app.downloads
        // Not all the way, which would remove a download by accident.
        content.swipeActions(edge: .trailing, allowsFullSwipe: false) {
            switch DownloadSwipeState(itemIds, expectedCount: expectedCount, downloads: downloads) {
            case .notDownloaded:
                if !app.isOffline {
                    Button(action: download) {
                        Label("Download", systemImage: "arrow.down.circle")
                    }
                    .tint(.accentColor)
                }
            case .downloading:
                Button(role: .destructive) {
                    // What's finished stays.
                    itemIds.filter { downloads.status(of: $0) != .completed }.forEach(downloads.remove)
                } label: {
                    Label("Cancel Download", systemImage: "xmark.circle")
                }
            case .downloaded:
                Button(role: .destructive) {
                    itemIds.forEach(downloads.remove)
                } label: {
                    Label("Remove Download", systemImage: "trash")
                }
            }
        }
    }
}

/// Loads the songs of a playlist once its row shows, since the downloads can't tell which songs belong to it.
private struct PlaylistDownloadSwipe: ViewModifier {
    var playlist: BaseItem

    @Environment(AppModel.self) private var app
    @State private var songIds: [String] = []

    func body(content: Content) -> some View {
        content
            .modifier(DownloadSwipe(itemIds: songIds, expectedCount: nil) {
                app.download(playlist)
            })
            .task(id: app.playlistGeneration) {
                if let songs = try? await app.songs(of: playlist) {
                    songIds = songs.map(\.id)
                }
            }
    }
}

extension View {
    /// Swiping the row of a song, album, or playlist to the left downloads it, or removes the download.
    func downloadSwipe(_ item: BaseItem) -> some View {
        modifier(ItemDownloadSwipe(item: item))
    }

    /// Swiping the row of an audiobook to the left downloads it, or removes the download.
    func downloadSwipe(_ book: Audiobook) -> some View {
        modifier(BookDownloadSwipe(book: book))
    }
}

private struct ItemDownloadSwipe: ViewModifier {
    var item: BaseItem

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        if item.isPlaylist {
            content.modifier(PlaylistDownloadSwipe(playlist: item))
        } else {
            // An album's downloads know their album, so it takes no request to tell whether it's complete.
            let ids = item.isAlbum ? app.downloads.records(in: item).map(\.id) : [item.id]
            content.modifier(DownloadSwipe(itemIds: ids, expectedCount: item.isAlbum ? item.childCount : nil) {
                app.download(item)
            })
        }
    }
}

private struct BookDownloadSwipe: ViewModifier {
    var book: Audiobook

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.modifier(DownloadSwipe(itemIds: book.parts.map(\.id), expectedCount: nil) {
            app.downloadAudiobook(book)
        })
    }
}
