import Foundation

/// The downloaded items, standing in for the server while it can't be reached. Saved lists keep only what
/// plays without the server, and lists that were never saved are put together from the downloads.
struct OfflineLibrary: Sendable {
    /// Finished downloads by ID, with the watched state and position recorded offline.
    private(set) var items: [String: BaseItem] = [:]
    /// Series, seasons, albums, artists, and folders that hold at least one download.
    private var containers: Set<String> = []
    /// Libraries holding YouTube channels, and the channels, to tell their videos apart from other episodes.
    private var youTubeLibraryIds: Set<String> = []
    private var channelIds: Set<String> = []
    private var libraryIds: Set<String> = []

    init() {}

    init(downloads: [BaseItem], libraryIds: Set<String>, youTubeLibraryIds: Set<String>, channelIds: Set<String>) {
        items = Dictionary(downloads.map { ($0.id, $0) }) { first, _ in first }
        for item in downloads {
            containers.formUnion([item.seriesId, item.seasonId, item.parentId, item.albumId].compactMap(\.self))
            containers.formUnion((item.albumArtists ?? []).compactMap(\.id))
            containers.formUnion((item.artistItems ?? []).compactMap(\.id))
        }
        self.libraryIds = libraryIds
        self.youTubeLibraryIds = youTubeLibraryIds
        self.channelIds = channelIds
    }

    // MARK: - Saved lists

    /// Whether an item can be used without the server: a downloaded file, or something that holds one.
    /// Libraries, folders, collections, and playlists stay, since there's no telling what they hold.
    func isAvailable(_ item: BaseItem) -> Bool {
        if item.isPlaylist || item.isContainer && !item.isSeries && !item.isSeason {
            return true
        }
        if item.isDownloadable {
            return items[item.id] != nil
        }
        switch item.type {
        case ItemType.series, ItemType.season, ItemType.musicAlbum, ItemType.musicArtist:
            return containers.contains(item.id)
        default:
            return true
        }
    }

    /// The item with the watched state and position of its download, which includes progress made offline.
    func updating(_ item: BaseItem) -> BaseItem {
        guard let data = items[item.id]?.userData else {
            return item
        }
        var item = item
        item.userData = data
        return item
    }

    func filter(_ list: [BaseItem]) -> [BaseItem] {
        list.filter(isAvailable).map(updating)
    }

    func filter(_ response: ItemsResponse) -> ItemsResponse {
        let kept = filter(response.items)
        return ItemsResponse(items: kept, totalRecordCount: kept.count, startIndex: response.startIndex)
    }

    // MARK: - Lists from downloads

    /// A download, or a series, season, or album put together from its downloads.
    func item(_ id: String) -> BaseItem? {
        if let item = items[id] {
            return item
        }
        return (albums + series + seasons()).first { $0.id == id }
    }

    /// The downloads, and the albums and series they belong to, matching a query as far as they can tell.
    func items(matching query: ItemQuery) -> [BaseItem] {
        var pool = Array(items.values)
        if query.includeItemTypes.contains(ItemType.musicAlbum) {
            pool += albums
        }
        if query.includeItemTypes.contains(ItemType.series) {
            pool += series
        }
        let result = pool.filter { matches($0, query) }
        return page(sorted(result, by: query.sortBy, order: query.sortOrder), start: query.startIndex, limit: query.limit)
    }

    /// The artists of the downloaded songs.
    func albumArtists(matching query: ItemQuery) -> [BaseItem] {
        var found: [String: BaseItem] = [:]
        for song in items.values where song.isAudio {
            for artist in song.albumArtists ?? [] {
                guard let id = artist.id, found[id] == nil else {
                    continue
                }
                var item = BaseItem(id: id, name: artist.name, type: ItemType.musicArtist)
                item.sortName = artist.name
                item.isFolder = true
                found[id] = item
            }
        }
        let result = found.values.filter { matchesText($0, query) }
        return page(sorted(result, by: ["SortName"], order: query.sortOrder), start: query.startIndex, limit: query.limit)
    }

    /// Videos started but not finished, most recently watched first.
    func resumable(limit: Int, parentId: String?) -> [BaseItem] {
        let started = items.values.filter { $0.isPlayable && $0.hasResumePosition && isInside(parentId, $0) }
        let sorted = started.sorted { ($0.userData?.lastPlayedDate ?? .distantPast) > ($1.userData?.lastPlayedDate ?? .distantPast) }
        return Array(sorted.prefix(limit))
    }

    func seasons(of seriesId: String) -> [BaseItem] {
        seasons().filter { $0.seriesId == seriesId }.sorted { ($0.indexNumber ?? 0) < ($1.indexNumber ?? 0) }
    }

    func episodes(seriesId: String, seasonId: String?) -> [BaseItem] {
        let found = items.values.filter { $0.seriesId == seriesId && (seasonId == nil || $0.seasonId == seasonId) }
        return sorted(Array(found), by: ["ParentIndexNumber", "IndexNumber", "SortName"], order: ["Ascending"])
    }

    // MARK: - Containers

    private var albums: [BaseItem] {
        var found: [String: BaseItem] = [:]
        for song in items.values where song.isAudio {
            guard let id = song.albumId, found[id] == nil else {
                continue
            }
            var album = BaseItem(id: id, name: song.album, type: ItemType.musicAlbum)
            album.sortName = song.album
            album.isFolder = true
            album.albumArtist = song.albumArtist
            album.albumArtists = song.albumArtists
            album.artistItems = song.albumArtists
            album.productionYear = song.productionYear
            album.premiereDate = song.premiereDate
            album.dateCreated = song.dateCreated
            album.imageTags = song.albumPrimaryImageTag.map { ["Primary": $0] }
            found[id] = album
        }
        return Array(found.values)
    }

    private var series: [BaseItem] {
        var found: [String: BaseItem] = [:]
        for episode in items.values {
            guard let id = episode.seriesId, found[id] == nil else {
                continue
            }
            var series = BaseItem(id: id, name: episode.seriesName, type: ItemType.series)
            series.sortName = episode.seriesName
            series.isFolder = true
            series.imageTags = episode.seriesPrimaryImageTag.map { ["Primary": $0] }
            if let tag = episode.seriesThumbImageTag {
                series.imageTags = (series.imageTags ?? [:]).merging(["Thumb": tag]) { first, _ in first }
            }
            series.dateCreated = episode.dateCreated
            found[id] = series
        }
        return Array(found.values)
    }

    private func seasons() -> [BaseItem] {
        var found: [String: BaseItem] = [:]
        for episode in items.values {
            guard let id = episode.seasonId, found[id] == nil else {
                continue
            }
            var season = BaseItem(id: id, name: episode.seasonName, type: ItemType.season)
            season.isFolder = true
            season.seriesId = episode.seriesId
            season.seriesName = episode.seriesName
            season.parentId = episode.seriesId
            season.indexNumber = episode.parentIndexNumber
            season.seriesPrimaryImageTag = episode.seriesPrimaryImageTag
            found[id] = season
        }
        return Array(found.values)
    }

    // MARK: - Matching

    private func matches(_ item: BaseItem, _ query: ItemQuery) -> Bool {
        if !query.ids.isEmpty, !query.ids.contains(item.id) {
            return false
        }
        if !query.includeItemTypes.isEmpty, !query.includeItemTypes.contains(item.type ?? "") {
            return false
        }
        if query.excludeItemTypes.contains(item.type ?? "") {
            return false
        }
        if !query.mediaTypes.isEmpty, !query.mediaTypes.contains(item.mediaType ?? "") {
            return false
        }
        if let parentId = query.parentId, !(query.recursive ? isInside(parentId, item) : item.parentId == parentId) {
            return false
        }
        if !query.artistIds.isEmpty {
            let artists = Set(((item.artistItems ?? []) + (item.albumArtists ?? [])).compactMap(\.id))
            if artists.isDisjoint(with: query.artistIds) {
                return false
            }
        }
        if !query.albumArtistIds.isEmpty, Set((item.albumArtists ?? []).compactMap(\.id)).isDisjoint(with: query.albumArtistIds) {
            return false
        }
        if let played = query.isPlayed, item.isPlayed != played {
            return false
        }
        if let favorite = query.isFavorite, item.isFavorite != favorite {
            return false
        }
        for filter in query.filters {
            switch filter {
            case "IsFavorite" where !item.isFavorite: return false
            case "IsPlayed" where !item.isPlayed: return false
            case "IsUnplayed" where item.isPlayed: return false
            case "IsResumable" where !item.hasResumePosition: return false
            default: break
            }
        }
        if !query.genres.isEmpty, Set(item.genres ?? []).isDisjoint(with: query.genres) {
            return false
        }
        return matchesText(item, query)
    }

    private func matchesText(_ item: BaseItem, _ query: ItemQuery) -> Bool {
        if let term = query.searchTerm, !term.isEmpty {
            let fields = [item.name, item.seriesName, item.album, item.albumArtist].compactMap(\.self) + (item.artists ?? [])
            if !fields.contains(where: { $0.localizedStandardContains(term) }) {
                return false
            }
        }
        if let prefix = query.nameStartsWith, !prefix.isEmpty {
            let name = (item.sortName ?? item.displayName).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if !name.hasPrefix(prefix.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) {
                return false
            }
        }
        return true
    }

    /// Whether an item lies inside a series, season, album, or folder, or in a library. Downloads don't know
    /// their library, so YouTube libraries hold the videos of their channels and every other library the rest.
    private func isInside(_ parentId: String?, _ item: BaseItem) -> Bool {
        guard let parentId else {
            return true
        }
        if [item.parentId, item.seriesId, item.seasonId, item.albumId].contains(parentId) {
            return true
        }
        let isYouTube = channelIds.contains(item.seriesId ?? item.id)
        if youTubeLibraryIds.contains(parentId) {
            return isYouTube
        }
        if libraryIds.contains(parentId) {
            return !isYouTube
        }
        return false
    }

    // MARK: - Sorting

    private func sorted(_ list: [BaseItem], by keys: [String], order: [String]) -> [BaseItem] {
        if keys.first == "Random" {
            return list.shuffled()
        }
        return list.sorted { lhs, rhs in
            for (index, key) in keys.enumerated() {
                let result = Self.compare(lhs, rhs, by: key)
                guard result != .orderedSame else {
                    continue
                }
                let descending = (order.indices.contains(index) ? order[index] : order.last) == "Descending"
                return descending ? result == .orderedDescending : result == .orderedAscending
            }
            return false
        }
    }

    private static func compare(_ lhs: BaseItem, _ rhs: BaseItem, by key: String) -> ComparisonResult {
        switch key {
        case "SortName", "Name":
            return (lhs.sortName ?? lhs.displayName).localizedStandardCompare(rhs.sortName ?? rhs.displayName)
        case "SeriesSortName":
            return (lhs.seriesName ?? "").localizedStandardCompare(rhs.seriesName ?? "")
        case "Album":
            return (lhs.album ?? "").localizedStandardCompare(rhs.album ?? "")
        case "AlbumArtist", "Artist":
            return (lhs.albumArtist ?? "").localizedStandardCompare(rhs.albumArtist ?? "")
        case "ParentIndexNumber":
            return compare(lhs.parentIndexNumber ?? 0, rhs.parentIndexNumber ?? 0)
        case "IndexNumber":
            return compare(lhs.indexNumber ?? 0, rhs.indexNumber ?? 0)
        case "ProductionYear":
            return compare(lhs.productionYear ?? 0, rhs.productionYear ?? 0)
        case "PremiereDate":
            return compare(lhs.uploadDate ?? .distantPast, rhs.uploadDate ?? .distantPast)
        case "DateCreated", "DateLastContentAdded":
            return compare(lhs.dateCreated ?? .distantPast, rhs.dateCreated ?? .distantPast)
        case "DatePlayed":
            return compare(lhs.userData?.lastPlayedDate ?? .distantPast, rhs.userData?.lastPlayedDate ?? .distantPast)
        case "Runtime":
            return compare(lhs.runTimeTicks ?? 0, rhs.runTimeTicks ?? 0)
        case "CommunityRating":
            return compare(lhs.communityRating ?? 0, rhs.communityRating ?? 0)
        case "PlayCount":
            return compare(lhs.userData?.playCount ?? 0, rhs.userData?.playCount ?? 0)
        default:
            return .orderedSame
        }
    }

    private static func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        lhs < rhs ? .orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame
    }

    private func page(_ list: [BaseItem], start: Int, limit: Int?) -> [BaseItem] {
        let tail = list.dropFirst(max(0, start))
        return Array(limit.map { tail.prefix($0) } ?? tail)
    }
}
