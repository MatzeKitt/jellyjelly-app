import SwiftUI

/// Right-click actions, the Mac counterpart of JellyGoose's long-press menu.
struct ItemContextMenu: ViewModifier {
    var item: BaseItem
    /// Actions added to the end, for where the item is shown.
    var extra: AnyView?
    /// What the remote's play button does instead of "Play" from the menu, like continuing where it was left.
    var play: (() -> Void)?
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        // The builder runs with every card's body, so the items live in their own view and are only built for the menu.
        content
            .contextMenu {
                ItemMenuItems(item: item, app: app)
                if let extra {
                    Divider()
                    extra
                }
            }
            // The remote's play button plays the focused item rather than what's playing.
            .playsOnPlayPause(play ?? app.playAction(for: item))
    }
}

extension AppModel {
    /// What "Play" in an item's menu does, or `nil` for items that don't play, like a library.
    func playAction(for item: BaseItem) -> (() -> Void)? {
        if item.isMusic {
            return { self.playMusic(item) }
        }
        if item.isAudiobook {
            return { self.playAudiobook(item) }
        }
        if item.isPlayable || item.isSeries || item.isSeason {
            return { self.play(item) }
        }
        return nil
    }
}

private struct ItemMenuItems: View {
    var item: BaseItem
    var app: AppModel

    var body: some View {
        if item.isMusic {
            MusicMenuItems(item: item, app: app)
        } else if item.isAudiobook {
            AudiobookMenuItems(book: Audiobook(item: item, parts: [item]), app: app)
        } else {
            videoItems
        }
    }

    @ViewBuilder
    private var videoItems: some View {
        if item.isPlayable || item.isSeries || item.isSeason {
            Button {
                app.play(item)
            } label: {
                Label(item.hasResumePosition ? "Resume from \(Format.time(item.resumePosition))" : "Play", systemImage: "play.fill")
            }
            if item.hasResumePosition {
                Button {
                    app.play(item, mode: .beginning)
                } label: {
                    Label("Play from Beginning", systemImage: "backward.end.fill")
                }
            }
        }
        Button {
            app.open(item)
        } label: {
            Label("Show Details", systemImage: "info.circle")
        }
        if let channel = app.channel(for: item) {
            Button {
                app.open(channel)
            } label: {
                Label("Go to \(channel.displayName)", systemImage: "person.crop.circle")
            }
        } else if item.isEpisode, let seriesId = item.seriesId {
            Button {
                app.open(BaseItem(id: seriesId, name: item.seriesName, type: ItemType.series))
            } label: {
                Label("Go to Series", systemImage: "tv")
            }
        }
        Divider()
        Button {
            app.togglePlayed(item)
        } label: {
            if item.isPlayed {
                Label("Mark as Unwatched", systemImage: "eye.slash")
            } else {
                Label(item.isSeries || item.isSeason ? "Mark All as Watched" : "Mark as Watched", systemImage: "checkmark.circle")
            }
        }
        Button {
            app.toggleFavorite(item)
        } label: {
            Label(item.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: item.isFavorite ? "heart.slash" : "heart")
        }
        if item.hasResumePosition {
            Button {
                app.removeFromContinueWatching(item)
            } label: {
                Label("Remove from Continue Watching", systemImage: "xmark.circle")
            }
        }
        DownloadMenuItems(item: item, app: app)
    }
}

/// Downloading, cancelling, retrying, or removing an item, or everything in a container.
struct DownloadMenuItems: View {
    var item: BaseItem
    var app: AppModel

    var body: some View {
        if PlaybackSupport.hasDownloads {
            control
        }
    }

    @ViewBuilder
    private var control: some View {
        if item.isDownloadable {
            Divider()
            switch app.downloads.status(of: item.id) {
            case nil:
                Button {
                    app.download(item)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
            case .queued, .downloading:
                Button {
                    app.downloads.remove(item.id)
                } label: {
                    Label("Cancel Download", systemImage: "xmark.circle")
                }
            case .failed:
                Button {
                    app.downloads.retry(item.id)
                } label: {
                    Label("Retry Download", systemImage: "arrow.clockwise")
                }
                Button {
                    app.downloads.remove(item.id)
                } label: {
                    Label("Cancel Download", systemImage: "xmark.circle")
                }
            case .completed:
                Button(role: .destructive) {
                    app.downloads.remove(item.id)
                } label: {
                    Label("Remove Download", systemImage: "trash")
                }
            }
        } else if item.isSeries || item.isSeason || item.isAlbum || (item.isPlaylist && item.isMusic)
                    || item.type == ItemType.boxSet || item.type == ItemType.folder {
            Divider()
            Button {
                app.download(item)
            } label: {
                Label(containerDownloadTitle, systemImage: "arrow.down.circle")
            }
            if !item.isMusic {
                Button {
                    app.download(item, unwatchedOnly: true)
                } label: {
                    Label("Download Unwatched", systemImage: "eye.slash")
                }
            }
            let downloaded = app.downloads.records(in: item).count
            if downloaded > 0 {
                Button(role: .destructive) {
                    app.removeDownload(item)
                } label: {
                    Label(downloaded == 1 ? "Remove 1 Download" : "Remove \(downloaded) Downloads", systemImage: "trash")
                }
            }
        }
    }

    private var containerDownloadTitle: String {
        if item.isSeason {
            return String(localized: "Download Season")
        }
        if item.isAlbum {
            return String(localized: "Download Album")
        }
        if item.isPlaylist {
            return String(localized: "Download Playlist")
        }
        if item.isSeries {
            return app.isYouTube(item) ? String(localized: "Download Videos") : String(localized: "Download Series")
        }
        return String(localized: "Download All")
    }
}

extension View {
    func itemContextMenu(_ item: BaseItem, extra: AnyView? = nil, play: (() -> Void)? = nil) -> some View {
        modifier(ItemContextMenu(item: item, extra: extra, play: play))
    }
}

extension Array where Element == BaseItem {
    /// Applies a broadcast user-data change to a local copy of a list.
    mutating func apply(_ change: ItemChange?) {
        guard let change, let index = firstIndex(where: { $0.id == change.itemId }) else {
            return
        }
        self[index].userData = change.userData ?? self[index].userData
    }

    /// The favorites, then everything else, each in the order they were in.
    var favoritesFirst: [BaseItem] {
        filter(\.isFavorite) + filter { !$0.isFavorite }
    }
}
