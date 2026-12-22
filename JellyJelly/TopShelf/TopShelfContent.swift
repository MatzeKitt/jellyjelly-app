import Foundation

/// What the Apple TV's Top Shelf shows while JellyJelly is in the top row of the Home Screen: the rows the app
/// last saw on Home. The app writes it into the container it shares with its Top Shelf extension, which can't
/// reach the server on its own, and the extension reads it whenever the system asks.
struct TopShelfContent: Codable, Equatable {
    struct Section: Codable, Equatable {
        /// Already in the app's language, as the extension has no strings of its own.
        var title: String
        var items: [Item]
    }

    struct Item: Codable, Equatable {
        enum Kind: String, Codable {
            case video
            case audiobook
            case music
        }

        enum Shape: String, Codable {
            /// 16:9, for videos.
            case landscape
            /// For audiobook and album covers.
            case square
        }

        /// Unique within the content, as the link opening the item names it.
        var id: String
        var kind: Kind
        var title: String
        var imageURL: URL?
        var shape: Shape
        /// How much was played, between 0 and 1.
        var progress: Double?
        /// The encoded item the app plays, which the extension passes on without reading.
        var payload: Data

        /// Opens the app and plays the item.
        var link: URL {
            var components = URLComponents()
            components.scheme = TopShelfContent.scheme
            components.host = TopShelfContent.linkHost
            components.path = "/" + id
            return components.url!
        }
    }

    var sections: [Section]

    static let appGroup = "group.com.kittmedia.JellyJelly"
    static let scheme = "jellyjelly"
    private static let linkHost = "top-shelf"

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("TopShelf.json")
    }

    static func load() -> TopShelfContent? {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(TopShelfContent.self, from: data)
    }

    /// Saves the content, or removes it, so the Top Shelf shows the app's static image again.
    static func save(_ content: TopShelfContent?) {
        guard let fileURL else {
            return
        }
        if let content, !content.sections.isEmpty {
            try? JSONEncoder().encode(content).write(to: fileURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    /// The item a link from the Top Shelf names.
    func item(for link: URL) -> Item? {
        guard link.scheme == Self.scheme, link.host == Self.linkHost else {
            return nil
        }
        let id = String(link.path.dropFirst())
        return sections.lazy.flatMap(\.items).first { $0.id == id }
    }
}
