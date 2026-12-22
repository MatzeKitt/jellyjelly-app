import Foundation
import TVServices

/// Keeps the Top Shelf in step with Home, and plays what's picked there.
extension AppModel {
    /// What was saved last, so unchanged rows don't make the system reload the Top Shelf.
    private static var savedTopShelf: TopShelfContent?

    /// The most items a row of the Top Shelf shows.
    private static let topShelfLimit = 20

    /// Saves the rows for the Top Shelf, which reloads once they changed.
    func saveTopShelf(_ sections: [TopShelfContent.Section]) {
        let sections = sections
            .map { TopShelfContent.Section(title: $0.title, items: Array($0.items.prefix(Self.topShelfLimit))) }
            .filter { !$0.items.isEmpty }
        let content = sections.isEmpty ? nil : TopShelfContent(sections: sections)
        guard content != Self.savedTopShelf else {
            return
        }
        Self.savedTopShelf = content
        TopShelfContent.save(content)
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// Leaves the Top Shelf with the static image, e.g. after signing out.
    func clearTopShelf() {
        Self.savedTopShelf = nil
        TopShelfContent.save(nil)
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// A video, shown with the series' name for an episode, like the cards on Home.
    func topShelfItem(video item: BaseItem, id: String) -> TopShelfContent.Item? {
        var title = item.displayName
        if item.isEpisode, !isYouTube(item), let series = item.seriesName {
            title = [series, item.episodeLabel].compactMap { $0 }.joined(separator: " · ")
        }
        return topShelfItem(item, id: id, kind: .video, title: title, imageURL: client?.thumbURL(item, width: 820),
                            shape: .landscape, progress: item.progress)
    }

    func topShelfItem(book: Audiobook, id: String) -> TopShelfContent.Item? {
        topShelfItem(book.item, id: id, kind: .audiobook, title: book.item.displayName,
                     imageURL: coverURL(of: book, width: 620), shape: .square, progress: book.progress)
    }

    func topShelfItem(music entry: MusicContinueList.Entry, id: String) -> TopShelfContent.Item? {
        topShelfItem(entry.item, id: id, kind: .music, title: entry.item.displayName,
                     imageURL: client?.coverURL(entry.item, width: 620), shape: .square, progress: nil)
    }

    private func topShelfItem(_ item: BaseItem, id: String, kind: TopShelfContent.Item.Kind, title: String, imageURL: URL?,
                              shape: TopShelfContent.Item.Shape, progress: Double?) -> TopShelfContent.Item? {
        let encoder = JSONEncoder()
        // The same item encodes the same, so unchanged rows compare equal.
        encoder.outputFormatting = .sortedKeys
        guard let payload = try? encoder.encode(item) else {
            return nil
        }
        return TopShelfContent.Item(id: id, kind: kind, title: title, imageURL: imageURL, shape: shape,
                                    progress: progress, payload: payload)
    }

    /// Continues an item picked on the Top Shelf, once signed in when the link launched the app.
    func openLink(_ url: URL) {
        guard url.scheme == TopShelfContent.scheme else {
            return
        }
        guard phase == .signedIn else {
            pendingLink = phase == .launching ? url : nil
            return
        }
        guard let entry = TopShelfContent.load()?.item(for: url),
              let item = try? JSONDecoder().decode(BaseItem.self, from: entry.payload)
        else {
            return
        }
        showsNowPlaying = false
        switch entry.kind {
        case .video:
            Task {
                // The position may have moved on since the Top Shelf was saved, e.g. on another device.
                let current = try? await client?.item(item.id)
                play(current ?? item)
            }
        case .audiobook:
            playAudiobook(item)
        case .music:
            if let continued = music.continueList.entries.first(where: { $0.id == item.id }) {
                continueMusic(continued)
            } else {
                play(item)
            }
        }
    }
}
