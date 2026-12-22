import TVServices

/// Fills the Top Shelf with the rows the app saved, or leaves the static image when there are none, e.g.
/// before the first sign-in.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        guard let content = TopShelfContent.load() else {
            return nil
        }
        let sections = content.sections.filter { !$0.items.isEmpty }.map { section in
            let collection = TVTopShelfItemCollection(items: section.items.map(makeItem))
            collection.title = section.title
            return collection
        }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }

    private func makeItem(_ entry: TopShelfContent.Item) -> TVTopShelfSectionedItem {
        let item = TVTopShelfSectionedItem(identifier: entry.id)
        item.title = entry.title
        item.imageShape = entry.shape == .square ? .square : .hdtv
        // The URL asks for an image wide enough for both scales.
        item.setImageURL(entry.imageURL, for: [.screenScale1x, .screenScale2x])
        if let progress = entry.progress {
            item.playbackProgress = progress
        }
        // Selecting an item continues it, like on Home, and so does the Play button.
        let action = TVTopShelfAction(url: entry.link)
        item.displayAction = action
        item.playAction = action
        return item
    }
}
