#if os(macOS)
import AppKit
#elseif os(watchOS)
import WatchKit
#else
import UIKit
#endif
import Foundation
import Network
import Observation

enum SidebarSection: Hashable {
    case home
    case subscriptions
    case search
    case favorites
    case downloads
    case library(String)
    case music(MusicSection)
    /// A library of the type "Books", showing its audiobooks.
    case audiobooks(String)
    case settings
    /// Everything that doesn't get its own tab in the compact layout: favorites, music, libraries, and settings.
    case browse
}

enum MusicSection: String, CaseIterable, Hashable {
    case listenNow
    case albums
    case artists
    case songs
    case playlists

    var title: String {
        switch self {
        case .listenNow: String(localized: "Listen Now")
        case .albums: String(localized: "Albums")
        case .artists: String(localized: "Artists")
        case .songs: String(localized: "Songs")
        case .playlists: String(localized: "Playlists")
        }
    }

    var systemImage: String {
        switch self {
        case .listenNow: "play.circle.fill"
        case .albums: "opticaldisc.fill"
        case .artists: "music.mic"
        case .songs: "music.note"
        case .playlists: "music.note.list"
        }
    }
}

/// Which side panel the full Now Playing view shows. Audiobooks show their chapters instead.
enum NowPlayingPanel: Hashable {
    case queue
    case lyrics
    case chapters
}

/// Creating a playlist, optionally with songs in it, or renaming one.
enum PlaylistSheet: Identifiable {
    case create(adding: [BaseItem])
    case edit(BaseItem)

    var id: String {
        switch self {
        case let .create(items): "create:" + items.map(\.id).joined(separator: ",")
        case let .edit(playlist): "edit:" + playlist.id
        }
    }
}

enum Route: Hashable {
    case item(BaseItem)
    case library(BaseItem)
    /// An audiobook, given by one of its files or by the folder of a book made of several files.
    case audiobook(BaseItem)
}

/// A user-data change, broadcast so every list can patch its copy of the item.
struct ItemChange: Equatable {
    var itemId: String
    var userData: UserItemData?
    var sequence: Int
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

struct PlayRequest: Identifiable {
    let id = UUID()
    var item: BaseItem
    var queue: [BaseItem]
}

enum StartMode {
    case automatic
    case resume
    case beginning
}

@MainActor
@Observable
final class AppModel {
    enum Phase {
        case launching
        case signedOut
        case signedIn
    }

    static let shared = AppModel()

    let settings = AppSettings.shared
    let downloads = DownloadManager()

    var phase: Phase = .launching {
        didSet {
            #if os(tvOS)
            if phase != .launching, let link = pendingLink {
                pendingLink = nil
                openLink(link)
            }
            #endif
        }
    }
    var client: JellyfinClient?
    var user: UserDto?
    var serverName: String?
    var serverVersion: String?
    var libraries: [BaseItem] = []
    var channels: [BaseItem] = []
    var musicLibraries: [BaseItem] = []
    /// Libraries of the type "Books", which hold audiobooks.
    var audiobookLibraries: [BaseItem] = []
    /// The user's music playlists, for "Add to Playlist" menus.
    var musicPlaylists: [BaseItem] = []

    @ObservationIgnored private(set) lazy var music = MusicPlayer(app: self)
    /// Whether the Now Playing view covers the main window.
    var showsNowPlaying = false
    var nowPlayingPanel = NowPlayingPanel.queue
    var playlistSheet: PlaylistSheet?
    /// Bumped whenever a playlist's contents changed, so open playlist pages reload.
    var playlistGeneration = 0

    var section: SidebarSection = .home {
        didSet {
            if oldValue != section {
                path = []
            }
        }
    }
    var path: [Route] = []

    #if os(watchOS)
    /// The Apple Watch plays music and audiobooks only.
    var showsFullPlayer: Bool { false }
    #else
    var player: PlayerModel?
    /// Whether the player shows in the app, full or as the mini player, as opposed to in picture in picture.
    var showsPlayer: Bool { player.map { !$0.isPictureInPicture } ?? false }
    /// Whether the player covers the main window, as opposed to playing in picture in picture or the mini player.
    var showsFullPlayer: Bool { player.map { !$0.isPictureInPicture && !$0.isMiniPlayer } ?? false }
    #endif
    var resumePrompt: PlayRequest?
    var lastChange: ItemChange?
    var errorMessage: String?
    /// Bumped whenever content should be reloaded from the server.
    var refreshGeneration = 0 {
        didSet {
            lastRefresh = .now
        }
    }
    /// Whether the server can't be reached. Pages then show what they showed before, limited to the downloads.
    private(set) var isOffline = false

    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    /// When pages last loaded from the server, so they reload once they're getting old.
    @ObservationIgnored private var lastRefresh = Date.now
    @ObservationIgnored private var refreshTimer: Task<Void, Never>?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    #if os(tvOS)
    /// A link from the Top Shelf that launched the app, opened once the session is restored.
    @ObservationIgnored var pendingLink: URL?
    #endif

    private var changeSequence = 0

    // MARK: - Session

    /// Opens the main window right away with the saved session, while asking the server whether it's there.
    /// Without an answer within a few seconds, pages show what was saved, and the downloads play.
    func restoreSession() async {
        let defaults = UserDefaults.standard
        guard let server = defaults.string(forKey: "serverURL"),
              let url = URL(string: server),
              let userId = defaults.string(forKey: "userId"),
              let token = Keychain.get("token:\(userId)")
        else {
            phase = .signedOut
            return
        }
        let client = JellyfinClient(serverURL: url, token: token, userId: userId)
        let probe = client.checkReachability(blocking: true)
        connect(client)
        user = UserDto(id: userId, name: defaults.string(forKey: "userName"), primaryImageTag: defaults.string(forKey: "userImageTag"))
        serverName = defaults.string(forKey: "serverName")
        serverVersion = defaults.string(forKey: "serverVersion")
        downloads.activate(client: client, userId: userId)
        phase = .signedIn
        if let info = await probe.value {
            rememberServer(info)
            guard await verifyUser(client) else {
                return
            }
            await client.reportCapabilities()
        }
        await loadLibraries()
        await music.restore()
        if client.isOffline, libraries.isEmpty, musicLibraries.isEmpty, audiobookLibraries.isEmpty, downloads.hasCompleted {
            // Nothing was saved to browse yet, but the downloads play.
            section = .downloads
        }
    }

    func completeSignIn(serverURL: URL, result: AuthenticationResult) async {
        guard let token = result.accessToken, let user = result.user else {
            return
        }
        let defaults = UserDefaults.standard
        defaults.set(serverURL.absoluteString, forKey: "serverURL")
        defaults.set(user.id, forKey: "userId")
        Keychain.set(token, for: "token:\(user.id)")
        rememberUser(user)
        let client = JellyfinClient(serverURL: serverURL, token: token, userId: user.id)
        await finishSignIn(client: client, user: user)
        #if os(iOS)
        CompanionLink.shared.shareServer()
        #endif
    }

    private func finishSignIn(client: JellyfinClient, user: UserDto) async {
        connect(client)
        self.user = user
        downloads.activate(client: client, userId: user.id)
        if let info = try? await client.publicSystemInfo() {
            rememberServer(info)
        }
        phase = .signedIn
        await client.reportCapabilities()
        await loadLibraries()
        await music.restore()
    }

    /// Checks that the saved session is still valid, and signs out if the server rejects it.
    private func verifyUser(_ client: JellyfinClient) async -> Bool {
        do {
            let user = try await client.currentUser()
            self.user = user
            rememberUser(user)
        } catch APIError.http(401, _) {
            await signOut()
            return false
        } catch {
            // Checked again once the server can be reached.
        }
        return true
    }

    /// Keeps the name and picture of the user, which the sidebar shows while the server can't be reached.
    private func rememberUser(_ user: UserDto) {
        let defaults = UserDefaults.standard
        defaults.set(user.name, forKey: "userName")
        defaults.set(user.primaryImageTag, forKey: "userImageTag")
    }

    private func rememberServer(_ info: PublicSystemInfo) {
        serverName = info.serverName
        serverVersion = info.version
        let defaults = UserDefaults.standard
        defaults.set(info.serverName, forKey: "serverName")
        defaults.set(info.version, forKey: "serverVersion")
    }

    // MARK: - Connection

    /// Makes a client the session's one and follows whether its server can be reached.
    private func connect(_ client: JellyfinClient) {
        self.client = client
        isOffline = false
        client.cache?.prune()
        client.onReachabilityChange = { [weak self, weak client] offline in
            Task { @MainActor in
                guard let self, let client, self.client === client else {
                    return
                }
                self.reachabilityChanged(offline: offline)
            }
        }
        client.offlineLibrary = { [weak self] in
            self?.offlineLibrary ?? OfflineLibrary()
        }
        watchNetwork()
        lastRefresh = .now
        scheduleRefreshes()
    }

    /// The downloads, standing in for the server while it can't be reached.
    var offlineLibrary: OfflineLibrary {
        OfflineLibrary(
            downloads: downloads.completedItems,
            libraryIds: Set((libraries + musicLibraries + audiobookLibraries).map(\.id)),
            youTubeLibraryIds: Set(youTubeLibraries.map(\.id)),
            channelIds: channelIds
        )
    }

    private func reachabilityChanged(offline: Bool) {
        guard let client, offline == client.isOffline, offline != isOffline else {
            return
        }
        isOffline = offline
        // Pages reload: offline from what was saved, limited to the downloads; online from the server again.
        refreshGeneration += 1
        if offline {
            startReconnecting()
        } else {
            reconnected()
        }
    }

    /// Asks the server again and again while it can't be reached, less often the longer it stays away.
    private func startReconnecting() {
        guard reconnectTask == nil else {
            return
        }
        reconnectTask = Task { [weak self] in
            var delay = 5.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, self.isOffline, let client = self.client, !Task.isCancelled else {
                    return
                }
                _ = await client.checkReachability().value
                delay = min(delay * 2, 60)
            }
        }
    }

    /// Asks the server right away, e.g. after the user asked to try again.
    func reconnect() {
        client?.checkReachability()
    }

    /// Asks the server as soon as the Mac or device joins a network, instead of waiting for the next attempt.
    private func watchNetwork() {
        guard pathMonitor == nil else {
            return
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else {
                return
            }
            Task { @MainActor in
                if let self, self.isOffline {
                    self.reconnect()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "JellyJelly.PathMonitor", qos: .utility))
        pathMonitor = monitor
    }

    private func reconnected() {
        reconnectTask?.cancel()
        reconnectTask = nil
        guard let client else {
            return
        }
        Task {
            if let info = try? await client.publicSystemInfo() {
                rememberServer(info)
            }
            guard await verifyUser(client) else {
                return
            }
            await client.reportCapabilities()
            await loadLibraries()
            downloads.reconnected()
        }
    }

    // MARK: - Refreshing

    /// How long pages show what they loaded while the app stays open.
    private static let refreshInterval: TimeInterval = 60 * 60
    /// How old pages may get before they reload when the app comes back to the front.
    private static let activationRefreshAge: TimeInterval = 5 * 60

    /// Reloads pages every hour, and when the app comes back after a while, so new videos show up without asking.
    private func scheduleRefreshes() {
        if refreshTimer == nil {
            refreshTimer = Task { [weak self] in
                while !Task.isCancelled {
                    guard let lastRefresh = self?.lastRefresh else {
                        return
                    }
                    // A refresh skipped for now is tried again a minute later.
                    let wait = max(lastRefresh.addingTimeInterval(Self.refreshInterval).timeIntervalSinceNow, 60)
                    try? await Task.sleep(for: .seconds(wait))
                    guard !Task.isCancelled else {
                        return
                    }
                    self?.refreshIfOlder(than: Self.refreshInterval)
                }
            }
        }
        guard activationObserver == nil else {
            return
        }
        #if os(macOS)
        let notification = NSApplication.didBecomeActiveNotification
        #elseif os(watchOS)
        let notification = WKApplication.didBecomeActiveNotification
        #else
        let notification = UIApplication.didBecomeActiveNotification
        #endif
        activationObserver = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applicationDidBecomeActive() }
        }
    }

    private func applicationDidBecomeActive() {
        if isOffline {
            reconnect()
        } else {
            refreshIfOlder(than: Self.activationRefreshAge)
        }
    }

    private func refreshIfOlder(than age: TimeInterval) {
        // A video in the full player covers the pages, and closing it reloads them anyway.
        guard phase == .signedIn, client != nil, !isOffline, !showsFullPlayer,
              Date.now.timeIntervalSince(lastRefresh) >= age
        else {
            return
        }
        // Music keeps the app running in the background; coming back to the front reloads instead.
        #if os(watchOS)
        guard WKApplication.shared().applicationState != .background else {
            return
        }
        #elseif !os(macOS)
        guard UIApplication.shared.applicationState != .background else {
            return
        }
        #endif
        refresh()
    }

    func signOut() async {
        reconnectTask?.cancel()
        reconnectTask = nil
        refreshTimer?.cancel()
        refreshTimer = nil
        closeVideo()
        // The saved queue and the albums and playlists to continue belong to this user.
        music.stop()
        music.continueList.removeAll()
        #if os(tvOS)
        clearTopShelf()
        #endif
        // Downloads stay on disk for the next sign-in of the same user.
        downloads.deactivate()
        if let client {
            await client.logout()
            client.onReachabilityChange = nil
            client.cache?.removeAll()
        }
        if let userId = user?.id {
            Keychain.remove("token:\(userId)")
        }
        UserDefaults.standard.removeObject(forKey: "userId")
        client = nil
        isOffline = false
        user = nil
        libraries = []
        channels = []
        musicLibraries = []
        audiobookLibraries = []
        musicPlaylists = []
        section = .home
        path = []
        phase = .signedOut
        #if os(iOS)
        CompanionLink.shared.shareServer()
        #endif
    }

    var lastServerURL: String {
        UserDefaults.standard.string(forKey: "serverURL") ?? ""
    }

    // MARK: - Libraries

    @ObservationIgnored private var librariesLoad: Task<Void, Never>?

    /// Loads libraries and channels; concurrent callers share one request.
    func loadLibraries() async {
        if let librariesLoad {
            await librariesLoad.value
            return
        }
        let task = Task { await fetchLibraries() }
        librariesLoad = task
        await task.value
        librariesLoad = nil
    }

    private func fetchLibraries() async {
        guard let client else {
            return
        }
        do {
            let views = try await client.userViews()
            // Music has its own sidebar section, and books their own page, instead of a library page.
            let unsupported: Set<String> = ["music", "books", "photos", "livetv", "playlists"]
            libraries = views.filter { !unsupported.contains($0.collectionType ?? "") }
            musicLibraries = views.filter { $0.collectionType == "music" }
            audiobookLibraries = views.filter { $0.collectionType == "books" }
            #if !os(watchOS)
            await loadChannels()
            #endif
            if hasMusic {
                await loadPlaylists()
            }
        } catch APIError.offline {
            // Nothing saved yet; the downloads still play.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Libraries holding YouTube channels: chosen in settings, or detected by name.
    var youTubeLibraries: [BaseItem] {
        let chosen = settings.youTubeLibraryIds
        if !chosen.isEmpty {
            return libraries.filter { chosen.contains($0.id) }
        }
        return libraries.filter { ($0.name ?? "").localizedCaseInsensitiveContains("youtube") }
    }

    var hasYouTube: Bool { !youTubeLibraries.isEmpty }

    func isYouTubeLibrary(_ id: String) -> Bool {
        youTubeLibraries.contains { $0.id == id }
    }

    private(set) var channelIds: Set<String> = []

    func loadChannels() async {
        guard let client else {
            return
        }
        var result: [BaseItem] = []
        for library in youTubeLibraries {
            var query = ItemQuery()
            query.parentId = library.id
            query.includeItemTypes = [ItemType.series]
            query.sortBy = ["DateLastContentAdded", "SortName"]
            query.sortOrder = ["Descending", "Ascending"]
            query.fields = ["Overview", "PrimaryImageAspectRatio", "RecursiveItemCount", "ChildCount"]
            if let response = try? await client.items(query) {
                result += response.items
            }
        }
        channels = result
        channelIds = Set(result.map(\.id))
    }

    /// Whether an item is a YouTube channel or one of its videos.
    func isYouTube(_ item: BaseItem) -> Bool {
        if channelIds.contains(item.id) {
            return true
        }
        if let seriesId = item.seriesId, channelIds.contains(seriesId) {
            return true
        }
        if let parentId = item.parentId, isYouTubeLibrary(parentId) {
            return true
        }
        return false
    }

    func channel(for item: BaseItem) -> BaseItem? {
        guard let seriesId = item.seriesId else {
            return nil
        }
        return channels.first { $0.id == seriesId }
    }

    func refresh() {
        refreshGeneration += 1
        Task {
            #if !os(watchOS)
            await loadChannels()
            #endif
            if hasMusic {
                await loadPlaylists()
            }
        }
    }

    // MARK: - Navigation

    func open(_ item: BaseItem) {
        showsNowPlaying = false
        if item.type == ItemType.collectionFolder || item.type == ItemType.userView {
            section = .library(item.id)
            return
        }
        if item.isAudiobook {
            openAudiobook(item)
            return
        }
        // A song opens on its album.
        if item.isAudio, let albumId = item.albumId {
            path.append(.item(BaseItem(id: albumId, name: item.album, type: ItemType.musicAlbum)))
            return
        }
        path.append(.item(item))
    }

    func openArtist(_ artist: NameIdPair) {
        guard let id = artist.id else {
            return
        }
        open(BaseItem(id: id, name: artist.name, type: ItemType.musicArtist))
    }

    func goBack() {
        if !path.isEmpty {
            path.removeLast()
        }
    }

    // MARK: - Item actions

    func togglePlayed(_ item: BaseItem) {
        guard let client else {
            return
        }
        let played = !item.isPlayed
        Task {
            do {
                let data = try await client.setPlayed(item.id, played: played)
                broadcast(item.id, data)
                if item.isSeries || item.isSeason {
                    refresh()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func toggleFavorite(_ item: BaseItem) {
        guard let client else {
            return
        }
        let favorite = !item.isFavorite
        Task {
            do {
                let data = try await client.setFavorite(item.id, favorite: favorite)
                broadcast(item.id, data)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func removeFromContinueWatching(_ item: BaseItem) {
        guard let client else {
            return
        }
        Task {
            do {
                try await client.updateUserData(item.id, UserDataUpdate(playbackPositionTicks: 0))
                var data = item.userData ?? UserItemData()
                data.playbackPositionTicks = 0
                data.playedPercentage = 0
                broadcast(item.id, data)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func broadcast(_ itemId: String, _ data: UserItemData?) {
        announce(itemId, data)
        downloads.apply(itemId, data)
    }

    /// Lets lists and the audio player patch their copies, without touching the downloads, e.g. for progress
    /// made offline that the downloads already recorded.
    func announce(_ itemId: String, _ data: UserItemData?) {
        changeSequence += 1
        lastChange = ItemChange(itemId: itemId, userData: data, sequence: changeSequence)
        // The channels and playlists show favorites first, so a favorite toggled anywhere moves them right away.
        channels.apply(lastChange)
        musicPlaylists.apply(lastChange)
        music.apply(itemId, data)
    }

    // MARK: - Downloads

    /// Whether an item can play: always while the server can be reached, otherwise only when downloaded or
    /// holding downloads.
    func isAvailable(_ item: BaseItem) -> Bool {
        guard isOffline else {
            return true
        }
        if item.isDownloadable {
            return downloads.offlineCopy(of: item.id) != nil
        }
        return offlineLibrary.isAvailable(item)
    }

    /// Downloads a video or song, or everything in a series, season, channel, album, playlist, or audiobook
    /// that isn't downloaded yet, right away; failed downloads in it are retried. `unwatchedOnly` leaves out
    /// watched videos.
    func download(_ item: BaseItem, unwatchedOnly: Bool = false) {
        if item.isAudiobook {
            downloadAudiobook(item)
            return
        }
        if item.isDownloadable {
            downloads.enqueue([item])
            return
        }
        Task {
            await downloadContents(of: item, unwatchedOnly: unwatchedOnly)
        }
    }

    private func downloadContents(of container: BaseItem, unwatchedOnly: Bool) async {
        do {
            var items = try await container.isMusic ? songs(of: container, withSizes: true) : videos(of: container, withSizes: true)
            if unwatchedOnly, !container.isMusic {
                items = items.filter { !$0.isPlayed }
            }
            for item in items {
                if case .failed = downloads.status(of: item.id) {
                    downloads.retry(item.id)
                }
            }
            downloads.enqueue(items.filter { downloads.status(of: $0.id) == nil })
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Everything a series, season, or channel downloads, in the order it downloads.
    func videos(of container: BaseItem, withSizes: Bool = false) async throws -> [BaseItem] {
        guard let client else {
            throw APIError.notAuthenticated
        }
        var query = ItemQuery()
        query.parentId = container.id
        query.includeItemTypes = [ItemType.episode, ItemType.movie, ItemType.video]
        if isYouTube(container) {
            // Newest uploads download first.
            query.sortBy = settings.feedOrder.sortBy
            query.sortOrder = Array(repeating: "Descending", count: query.sortBy.count)
        } else {
            query.sortBy = ["ParentIndexNumber", "IndexNumber", "SortName"]
            query.sortOrder = ["Ascending", "Ascending", "Ascending"]
        }
        query.fields = withSizes ? JellyfinClient.standardFields + ["MediaSources"] : ["ParentId"]
        query.enableTotalRecordCount = false
        return try await client.items(query).items
    }

    func removeDownload(_ item: BaseItem) {
        if item.isDownloadable {
            downloads.remove(item.id)
        } else {
            downloads.records(in: item).forEach { downloads.remove($0.id) }
        }
    }

    // MARK: - Playback

    func play(_ item: BaseItem, queue: [BaseItem] = [], mode: StartMode = .automatic) {
        guard isAvailable(item) else {
            errorMessage = String(localized: "“\(item.displayName)” isn't downloaded, so it can't play while the server can't be reached.")
            return
        }
        if item.isMusic {
            playMusic(item)
            return
        }
        if item.isAudiobook {
            playAudiobook(item, startOver: mode == .beginning)
            return
        }
        #if !os(watchOS)
        Task {
            await startPlayback(item, queue: queue, mode: mode)
        }
        #endif
    }

    /// Whether a video plays, in the app or in picture in picture.
    var isPlayingVideo: Bool {
        #if os(watchOS)
        false
        #else
        player != nil
        #endif
    }

    /// Closes the video, since music and video don't play at the same time.
    func closeVideo() {
        #if !os(watchOS)
        player?.close()
        #endif
    }

    #if !os(watchOS)
    private func startPlayback(_ item: BaseItem, queue: [BaseItem], mode: StartMode) async {
        guard let client else {
            return
        }
        var target = item
        var queue = queue
        // Containers play their next episode or first unwatched video.
        if item.isSeries || item.isSeason {
            guard let resolved = await firstPlayable(in: item, client: client) else {
                errorMessage = String(localized: "Nothing to play in \(item.displayName).")
                return
            }
            target = resolved.item
            queue = resolved.queue
        }
        let startAt: Double
        switch mode {
        case .beginning:
            startAt = 0
        case .resume:
            startAt = target.resumePosition
        case .automatic:
            if target.hasResumePosition {
                switch settings.resumeBehavior {
                case .ask:
                    resumePrompt = PlayRequest(item: target, queue: queue)
                    return
                case .resume:
                    startAt = target.resumePosition
                case .startOver:
                    startAt = 0
                }
            } else {
                startAt = 0
            }
        }
        if let player {
            player.close()
        }
        music.yieldToVideo()
        let model = PlayerModel(app: self, client: client, item: target, queue: queue, startAt: startAt)
        player = model
        model.start()
    }

    private func firstPlayable(in container: BaseItem, client: JellyfinClient) async -> (item: BaseItem, queue: [BaseItem])? {
        let seriesId = container.isSeries ? container.id : (container.seriesId ?? container.id)
        if container.isSeries, !isYouTube(container),
           let next = try? await client.nextUp(limit: 1, seriesId: container.id).first {
            let episodes = (try? await client.episodes(seriesId: seriesId)) ?? []
            let index = episodes.firstIndex { $0.id == next.id }
            return (next, index.map { Array(episodes[($0 + 1)...]) } ?? [])
        }
        var query = ItemQuery()
        query.parentId = container.id
        query.includeItemTypes = [ItemType.episode, ItemType.movie, ItemType.video]
        if isYouTube(container) {
            // Channels play like a feed: oldest unwatched upload first.
            query.sortBy = settings.feedOrder.sortBy
            query.sortOrder = Array(repeating: "Ascending", count: query.sortBy.count)
        } else {
            query.sortBy = ["ParentIndexNumber", "IndexNumber", "SortName"]
            query.sortOrder = ["Ascending", "Ascending", "Ascending"]
        }
        query.limit = 200
        guard let items = try? await client.items(query).items, !items.isEmpty else {
            return nil
        }
        let start = items.firstIndex { !$0.isPlayed } ?? 0
        return (items[start], Array(items[(start + 1)...]))
    }

    /// Dismisses the player and reloads once the server has the final position, so resume
    /// shelves and the channels' unwatched counts reflect what was just watched.
    func playerDidClose(after reports: Task<Void, Never>?) {
        player = nil
        music.videoDidClose()
        Task {
            await reports?.value
            refresh()
        }
    }
    #endif
}
