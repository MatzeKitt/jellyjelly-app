import Foundation
import Observation

/// Albums and playlists that were started but not played to the end, for Continue on Home. Jellyfin keeps
/// no record of them, so they're kept on this device.
@MainActor
@Observable
final class MusicContinueList {
    struct Entry: Codable, Identifiable, Hashable {
        /// The album or playlist.
        var item: BaseItem
        /// The song listening continues with.
        var songId: String
        var songName: String?
        var date: Date

        var id: String { item.id }
    }

    private static let key = "musicHistory"
    private static let limit = 20

    /// The album or playlist listened to last first.
    private(set) var entries: [Entry]

    init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        entries = data.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// Notes the song an album or playlist is at, which moves it to the front.
    func record(_ source: BaseItem, song: BaseItem) {
        entries.removeAll { $0.id == source.id }
        entries.insert(Entry(item: source, songId: song.id, songName: song.name, date: .now), at: 0)
        if entries.count > Self.limit {
            entries.removeLast(entries.count - Self.limit)
        }
        save()
    }

    func remove(_ id: String) {
        guard entries.contains(where: { $0.id == id }) else {
            return
        }
        entries.removeAll { $0.id == id }
        save()
    }

    func removeAll() {
        entries = []
        save()
    }

    private func save() {
        if entries.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else {
            UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self.key)
        }
    }
}
