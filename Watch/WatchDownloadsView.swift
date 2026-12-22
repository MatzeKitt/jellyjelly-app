import SwiftUI

/// The downloads on the watch, by album and audiobook: selecting one plays it, swiping removes it.
struct WatchDownloadsView: View {
    @Environment(AppModel.self) private var app
    @Environment(WatchNavigation.self) private var navigation

    /// The downloads of an album or a book. Songs without an album group by themselves.
    private struct Group: Identifiable {
        var id: String
        var title: String
        var subtitle: String?
        var records: [DownloadRecord]
        var isBook: Bool

        var items: [BaseItem] { records.map(\.item) }
    }

    var body: some View {
        let groups = self.groups
        List {
            ForEach(groups) { group in
                Button {
                    play(group)
                } label: {
                    row(group)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        group.records.forEach { app.downloads.remove($0.id) }
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                    if failure(in: group) != nil {
                        Button {
                            group.records.forEach { app.downloads.retry($0.id) }
                        } label: {
                            Label("Try Again", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
            if !groups.isEmpty {
                Section {
                } footer: {
                    Text(storage)
                }
            }
        }
        .overlay {
            if groups.isEmpty {
                EmptyMessage(title: "No Downloads", systemImage: "arrow.down.circle",
                             message: String(localized: "Download albums, playlists, and audiobooks to listen without your iPhone or the internet."))
            }
        }
        .navigationTitle("Downloads")
    }

    private var groups: [Group] {
        var books: [String: [DownloadRecord]] = [:]
        var albums: [String: [DownloadRecord]] = [:]
        for record in app.downloads.records.values where record.item.isAudioFile {
            if record.item.isAudiobook {
                books[Audiobook.groupKey(record.item), default: []].append(record)
            } else {
                albums[record.item.albumId ?? record.id, default: []].append(record)
            }
        }
        let bookGroups = books.map { key, records in
            let first = records.first!.item
            return Group(id: key, title: records.count > 1 ? Self.nonEmpty(first.album) ?? first.displayName : first.displayName,
                         subtitle: Self.nonEmpty(first.albumArtist) ?? first.artistLine, records: records, isBook: true)
        }
        let albumGroups = albums.map { key, records in
            let first = records.first!.item
            // A song by itself shows its own title, an album the album's.
            let title = records.count > 1 ? Self.nonEmpty(first.album) ?? first.displayName : first.displayName
            let subtitle = records.count > 1 ? Self.nonEmpty(first.albumArtist) ?? first.artistLine : first.artistLine ?? Self.nonEmpty(first.album)
            return Group(id: key, title: title, subtitle: subtitle, records: records, isBook: false)
        }
        return (bookGroups + albumGroups).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Files without an album tag often carry an empty one.
    private static func nonEmpty(_ text: String?) -> String? {
        text.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func row(_ group: Group) -> some View {
        let ids = group.records.map(\.id)
        let completed = group.records.filter(\.isComplete).count
        let artwork = group.records.lazy.compactMap { app.downloads.imageURL(for: $0.id, "cover") }.first
        return VStack(alignment: .leading, spacing: 4) {
            ItemRow(title: group.title, subtitle: detail(group, completed: completed), artwork: artwork)
            if completed < group.records.count {
                if let failure = failure(in: group) {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                } else {
                    ProgressView(value: app.downloads.transfer(of: ids).fraction)
                }
            }
        }
    }

    private func detail(_ group: Group, completed: Int) -> String {
        let bytes = group.records.reduce(Int64(0)) { $0 + ($1.fileBytes ?? $1.expectedBytes ?? 0) }
        var parts: [String] = []
        if completed < group.records.count {
            parts.append(String(localized: "\(completed) of \(group.records.count)"))
        } else if group.isBook || group.records.count == 1 {
            parts.append(group.subtitle ?? "")
        } else {
            parts.append(String(localized: "\(group.records.count) songs"))
        }
        parts.append(Format.bytes(Double(bytes)))
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func failure(in group: Group) -> String? {
        for record in group.records {
            if case let .failed(message) = app.downloads.status(of: record.id) {
                return message
            }
        }
        return nil
    }

    private var storage: String {
        let used = Format.bytes(Double(app.downloads.usedBytes))
        guard let available = app.downloads.availableBytes else {
            return String(localized: "\(used) used")
        }
        return String(localized: "\(used) used, \(Format.bytes(Double(available))) free")
    }

    /// Plays the downloaded songs of an album in their order, or continues the book.
    private func play(_ group: Group) {
        guard group.records.contains(where: \.isComplete) else {
            return
        }
        if group.isBook, let first = group.items.first {
            app.playAudiobook(group.records.count > 1 ? Audiobook.folder(of: first) : first)
        } else {
            let songs = group.records.filter(\.isComplete).map(\.item).sorted {
                ($0.parentIndexNumber ?? 0, $0.indexNumber ?? 0) < ($1.parentIndexNumber ?? 0, $1.indexNumber ?? 0)
            }
            app.music.play(songs, shuffle: false)
        }
        navigation.showNowPlaying()
    }
}
