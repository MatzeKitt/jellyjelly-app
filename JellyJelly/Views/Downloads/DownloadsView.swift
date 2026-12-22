import SwiftUI

/// Everything downloaded for offline use, in a tab for each kind, grouped by series, channel, or album.
struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    /// The tab shown; none is All.
    @State private var selectedKind: DownloadKind?
    @State private var filterText = ""
    @State private var showsFilter = false

    private var downloads: DownloadManager { app.downloads }

    var body: some View {
        let records = Array(downloads.records.values)
        let kinds = DownloadKind.allCases.filter { kind in records.contains { self.kind(of: $0) == kind } }
        // A tab whose last download is gone goes back to All.
        let shownKind = kinds.contains { $0 == selectedKind } ? selectedKind : nil
        let term = FilterTerm(filterText)
        let shown = records.filter { (shownKind == nil || kind(of: $0) == shownKind) && term.matches($0.item) }
        let pending = shown.filter { !$0.isComplete }.sorted { $0.addedAt < $1.addedAt }
        let completed = shown.filter(\.isComplete)
        // All shows each kind under its own heading, unless everything is of one kind.
        let headedKinds = shownKind == nil && kinds.count > 1 ? kinds.filter { kind in completed.contains { self.kind(of: $0) == kind } } : []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: String(localized: "Downloads"), subtitle: subtitle) {
                        if Metrics.filtersWithButton, !records.isEmpty {
                            FilterButton(isPresented: $showsFilter, isActive: !filterText.isEmpty)
                        }
                    }
                    if !records.isEmpty {
                        controls(kinds, shown: shownKind)
                    }
                }

                if shown.isEmpty, !records.isEmpty {
                    EmptyStateView(systemImage: "line.3.horizontal.decrease", title: String(localized: "Nothing to show"), message: String(localized: "Try a different filter."))
                        .frame(height: 400)
                }

                if !pending.isEmpty {
                    section(title: String(localized: "Downloading"), subtitle: String(localized: "\(pending.count) items")) {
                        ForEach(pending) { record in
                            DownloadRow(record: record) {}
                        }
                    }
                }

                if headedKinds.isEmpty {
                    groupSections(completed)
                } else {
                    ForEach(headedKinds) { kind in
                        let records = completed.filter { self.kind(of: $0) == kind }
                        VStack(alignment: .leading, spacing: 20) {
                            kindHeading(kind, records: records)
                            VStack(alignment: .leading, spacing: 36) {
                                groupSections(records)
                            }
                        }
                        .padding(.top, 12)
                    }
                }

                if downloads.records.isEmpty {
                    EmptyStateView(systemImage: "arrow.down.circle", title: String(localized: "No downloads yet"),
                                   message: platformText(mac: String(localized: "Right-click a movie, episode, video, song, or audiobook and choose “Download” to use it offline. Seasons, series, channels, albums, and playlists can be downloaded in one go."), touch: String(localized: "Touch and hold a movie, episode, video, song, or audiobook and choose “Download” to use it offline. Seasons, series, channels, albums, and playlists can be downloaded in one go.")))
                        .frame(height: 400)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: .top)
        .filterBar(text: $filterText, isPresented: $showsFilter)
        .pullToRefresh {
            await downloads.refreshUserData()
        }
        .task(id: app.refreshGeneration) {
            await downloads.refreshUserData()
        }
    }

    private var subtitle: String? {
        let count = downloads.records.values.filter(\.isComplete).count
        guard count > 0 else {
            return nil
        }
        var parts = [String(localized: "\(count) downloaded"), Format.bytes(Double(downloads.usedBytes))]
        if let free = downloads.availableBytes {
            parts.append(String(localized: "\(Format.bytes(Double(free))) free"))
        }
        return parts.joined(separator: " · ")
    }

    private func kind(of record: DownloadRecord) -> DownloadKind {
        let item = record.item
        if item.isAudiobook {
            return .audiobooks
        }
        if item.isAudio {
            return .music
        }
        return app.isYouTube(item) ? .youTube : .video
    }

    /// The tabs, if there's more than one kind, and the filter, which the iPhone and iPad have beside the title instead.
    @ViewBuilder
    private func controls(_ kinds: [DownloadKind], shown: DownloadKind?) -> some View {
        if Metrics.filtersWithButton {
            if kinds.count > 1 {
                tabs(kinds, shown: shown)
            }
        } else {
            HStack(spacing: 10) {
                if kinds.count > 1 {
                    tabs(kinds, shown: shown)
                } else {
                    Spacer()
                }
                FilterField(text: $filterText)
            }
            .padding(.trailing, Metrics.pagePadding)
        }
    }

    /// All, then one chip for each kind of download; on the iPhone, they scroll sideways when they don't fit.
    private func tabs(_ kinds: [DownloadKind], shown: DownloadKind?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                Button {
                    selectedKind = nil
                } label: {
                    FilterChip(title: String(localized: "All"), systemImage: "square.grid.2x2.fill", active: shown == nil)
                }
                .buttonStyle(.appPlain)
                .fixedSize()
                ForEach(kinds) { kind in
                    Button {
                        selectedKind = kind
                    } label: {
                        FilterChip(title: kind.title, systemImage: kind.systemImage, active: kind == shown)
                    }
                    .buttonStyle(.appPlain)
                    .fixedSize()
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
    }

    /// The heading of a kind in All, above the sections of its series, channels, and albums.
    private func kindHeading(_ kind: DownloadKind, records: [DownloadRecord]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: kind.systemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(palette.accent)
            Text(kind.title)
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(palette.text)
            Text(summary(records))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.accent)
        }
        .padding(.horizontal, Metrics.pagePadding)
    }

    private func groupSections(_ records: [DownloadRecord]) -> some View {
        ForEach(DownloadGroup.groups(from: records)) { group in
            section(title: group.title, subtitle: summary(group.records)) {
                ForEach(group.records) { record in
                    DownloadRow(record: record) {
                        play(record, in: group)
                    }
                }
            }
        }
    }

    private func summary(_ records: [DownloadRecord]) -> String {
        let bytes = records.reduce(Int64(0)) { $0 + ($1.fileBytes ?? 0) }
        return "\(records.count) · \(Format.bytes(Double(bytes)))"
    }

    private func section(title: String, subtitle: String?, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title, subtitle: subtitle)
                .padding(.horizontal, Metrics.pagePadding)
            LazyVStack(alignment: .leading, spacing: 6) {
                rows()
            }
            .padding(.horizontal, Metrics.pagePadding - 10)
        }
    }

    /// Up next continues with the following downloads of the same group, so autoplay keeps working offline.
    /// Songs play the album from there, and an audiobook's file plays in its book.
    private func play(_ record: DownloadRecord, in group: DownloadGroup) {
        let index = group.records.firstIndex { $0.id == record.id } ?? 0
        if record.item.isAudiobook {
            app.playAudiobook(from: record.item)
            return
        }
        if record.item.isAudio {
            app.music.play(group.records.map(\.item), startingAt: index)
            return
        }
        app.play(record.item, queue: group.records[(index + 1)...].map(\.item))
    }
}

/// The kinds of downloads, each with a tab and a heading in All, in the order they're shown.
private enum DownloadKind: CaseIterable, Identifiable {
    case video
    case youTube
    case audiobooks
    case music

    var id: Self { self }

    var title: String {
        switch self {
        case .video: String(localized: "Movies & Shows")
        case .youTube: "YouTube"
        case .audiobooks: String(localized: "Audiobooks")
        case .music: String(localized: "Music")
        }
    }

    var systemImage: String {
        switch self {
        case .video: "film.fill"
        case .youTube: "play.tv.fill"
        case .audiobooks: "books.vertical.fill"
        case .music: "music.note"
        }
    }
}

private struct DownloadGroup: Identifiable {
    var id: String
    var title: String
    var records: [DownloadRecord]

    static func groups(from records: [DownloadRecord]) -> [DownloadGroup] {
        // Books made of several files get a group each; books of a single file share one.
        let bookSizes = Dictionary(grouping: records.filter(\.item.isAudiobook)) { Audiobook.groupKey($0.item) }.mapValues(\.count)
        let grouped = Dictionary(grouping: records) { record in
            if record.item.isAudiobook {
                let key = Audiobook.groupKey(record.item)
                return (bookSizes[key] ?? 0) > 1 ? "book:" + key : "audiobooks"
            }
            if record.item.isAudio {
                return "album:" + (record.item.albumId ?? "")
            }
            return record.item.seriesId ?? (record.item.isMovie ? "movies" : "videos")
        }
        return grouped.map { key, records in
            let title: String = switch key {
            case "movies": String(localized: "Movies")
            case "videos": String(localized: "Videos")
            case "album:": String(localized: "Songs")
            case _ where key.hasPrefix("album:"): records.first?.item.album ?? String(localized: "Album")
            case "audiobooks": String(localized: "Audiobooks")
            case _ where key.hasPrefix("book:"): records.first?.item.album ?? String(localized: "Audiobook")
            default: records.first?.item.seriesName ?? String(localized: "Series")
            }
            return DownloadGroup(id: key, title: title, records: records.sorted(by: playbackOrder))
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func playbackOrder(_ lhs: DownloadRecord, _ rhs: DownloadRecord) -> Bool {
        let a = lhs.item
        let b = rhs.item
        if a.isAudiobook, b.isAudiobook, a.id != b.id, Audiobook.groupKey(a) == Audiobook.groupKey(b) {
            return Audiobook.sortedParts([a, b]).first?.id == a.id
        }
        if (a.parentIndexNumber ?? 0, a.indexNumber ?? 0) != (b.parentIndexNumber ?? 0, b.indexNumber ?? 0) {
            return (a.parentIndexNumber ?? 0, a.indexNumber ?? 0) < (b.parentIndexNumber ?? 0, b.indexNumber ?? 0)
        }
        if a.uploadDate != b.uploadDate {
            return (a.uploadDate ?? .distantPast) < (b.uploadDate ?? .distantPast)
        }
        return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
    }
}

private struct DownloadRow: View {
    var record: DownloadRecord
    var onPlay: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var hovering = false

    private var item: BaseItem { record.item }

    /// Covers and the stills of videos share one square, a still showing its middle, so every row lines up
    /// and the title and details keep their room.
    private var artworkSide: CGFloat { Metrics.compact(80, phone: 64) }

    private var artworkURL: URL? {
        if item.isAudioFile {
            return app.downloads.imageURL(for: record.id, "cover") ?? app.client?.coverURL(item, width: 160)
        }
        return app.downloads.imageURL(for: record.id, "thumb") ?? app.client?.thumbURL(item, width: 520)
    }

    var body: some View {
        let status = app.downloads.status(of: record.id)
        HStack(spacing: 18) {
            Button(action: onPlay) {
                ZStack(alignment: .bottomLeading) {
                    Color.black
                    RemoteImage(url: artworkURL)
                    if let progress = item.progress {
                        ProgressStrip(progress: progress)
                    }
                    if hovering, status == .completed {
                        Color.black.opacity(0.35)
                        Image(systemName: "play.fill")
                            .font(.system(size: 18))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if item.isPlayed, !item.isAudio {
                        WatchedBadge()
                            .padding(4)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }
                .frame(width: artworkSide, height: artworkSide)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.appPlain)
            .disabled(status != .completed)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                statusLine(status)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            actions(status)
        }
        .padding(10)
        .background(.white.opacity(hovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onHoverOrFocus { hovering = $0 }
        .itemContextMenu(item)
    }

    private var detail: String? {
        var parts: [String] = []
        if item.isAudioFile {
            parts = [item.artistLine, item.album].compactMap { $0 }
        } else if item.isEpisode {
            if let series = item.seriesName {
                parts.append(series)
            }
            if app.isYouTube(item) {
                if let date = Format.relativeDay(item.uploadDate) {
                    parts.append(date)
                }
            } else if let label = item.episodeLabel {
                parts.append(label)
            }
        } else if let year = item.productionYear {
            parts.append(String(year))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func statusLine(_ status: DownloadStatus?) -> some View {
        switch status {
        case .completed:
            Text(completedSummary)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.tertiaryText)
        case .downloading:
            TransferLine(itemId: record.id)
        case .queued:
            Text("Waiting to download…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.tertiaryText)
        case let .failed(message):
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.orange)
                .lineLimit(2)
        case nil:
            EmptyView()
        }
    }

    private var completedSummary: String {
        var parts: [String] = []
        if let duration = item.duration {
            parts.append(item.hasResumePosition ? String(localized: "\(Format.duration(duration - item.resumePosition)) left") : Format.duration(duration))
        }
        if let bytes = record.fileBytes {
            parts.append(Format.bytes(Double(bytes)))
        }
        if let fileName = record.fileName {
            parts.append((fileName as NSString).pathExtension.uppercased())
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func actions(_ status: DownloadStatus?) -> some View {
        HStack(spacing: 8) {
            switch status {
            case .completed:
                Button(action: onPlay) {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(CircleIconButtonStyle(size: 36))
                .help(item.hasResumePosition ? "Resume" : "Play")
                Button {
                    app.downloads.remove(record.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(CircleIconButtonStyle(size: 36))
                .help("Remove Download")
            case .failed:
                Button {
                    app.downloads.retry(record.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(CircleIconButtonStyle(size: 36))
                .help("Retry")
                cancelButton
            case .queued, .downloading:
                cancelButton
            case nil:
                EmptyView()
            }
        }
    }

    private var cancelButton: some View {
        Button {
            app.downloads.remove(record.id)
        } label: {
            Image(systemName: "xmark")
        }
        .buttonStyle(CircleIconButtonStyle(size: 36))
        .help("Cancel Download")
    }
}

/// Bytes received so far, in its own view so progress ticks don't redraw the whole list.
private struct TransferLine: View {
    var itemId: String

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        let progress = app.downloads.progress(of: itemId)
        VStack(alignment: .leading, spacing: 5) {
            ProgressView(value: progress?.fraction ?? 0)
                .progressViewStyle(.linear)
                .tint(palette.accent)
                .frame(maxWidth: 360)
            Text(label(progress))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(palette.tertiaryText)
        }
    }

    private func label(_ progress: DownloadProgress?) -> String {
        guard let progress, progress.received > 0 else {
            return String(localized: "Preparing…")
        }
        guard let fraction = progress.fraction else {
            return Format.bytes(Double(progress.received))
        }
        return String(localized: "\(Format.bytes(Double(progress.received))) of \(Format.bytes(Double(progress.expected))) · \(Int(fraction * 100))%")
    }
}
