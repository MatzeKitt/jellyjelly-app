import Foundation

enum APIError: LocalizedError {
    case invalidURL
    case http(Int, String?)
    case decoding(Error)
    case notAuthenticated
    /// The server can't be reached, and nothing was saved to answer the request with.
    case offline

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return String(localized: "The server address is not valid.")
        case .http(401, _):
            return String(localized: "The server rejected the credentials.")
        case let .http(code, message):
            if let message, !message.isEmpty {
                return String(localized: "Server error \(code): \(message)")
            }
            return String(localized: "Server error \(code).")
        case let .decoding(error):
            return String(localized: "Unexpected server response: \(error.localizedDescription)")
        case .notAuthenticated:
            return String(localized: "You are not signed in.")
        case .offline:
            return String(localized: "The server can't be reached right now.")
        }
    }
}

struct ClientIdentity: Sendable {
    static let clientName = "JellyJelly"

    var deviceId: String
    var deviceName: String
    var version: String

    static let current: ClientIdentity = {
        let defaults = UserDefaults.standard
        let deviceId: String
        if let stored = defaults.string(forKey: "deviceId") {
            deviceId = stored
        } else {
            deviceId = UUID().uuidString.lowercased()
            defaults.set(deviceId, forKey: "deviceId")
        }
        #if os(macOS)
        let name = Host.current().localizedName ?? "Mac"
        #elseif os(tvOS)
        let name = "Apple TV"
        #elseif os(watchOS)
        let name = "Apple Watch"
        #else
        let name = deviceModel
        #endif
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return ClientIdentity(deviceId: deviceId, deviceName: name, version: version)
    }()

    #if os(iOS)
    /// "iPhone" or "iPad", since iOS hides the name the user gave the device.
    private static var deviceModel: String {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
        return model.hasPrefix("iPad") ? "iPad" : "iPhone"
    }
    #endif
}

/// Thin async wrapper around the Jellyfin REST API.
final class JellyfinClient: @unchecked Sendable {
    let serverURL: URL
    let identity: ClientIdentity
    private(set) var token: String?
    private(set) var userId: String?
    private let session: URLSession
    /// Asks whether the server is there, apart from `session`, whose requests are cancelled when it isn't.
    private let probeSession: URLSession
    /// Saved answers for browsing while the server can't be reached; only for a signed-in user.
    let cache: ResponseCache?

    /// Called with `true` when the server stops answering and with `false` once it answers again.
    var onReachabilityChange: (@Sendable (_ offline: Bool) -> Void)?
    /// The downloads, which answer for the server while it can't be reached.
    var offlineLibrary: (@MainActor @Sendable () -> OfflineLibrary)?

    private let lock = NSLock()
    private var _isOffline = false
    private var probe: Task<PublicSystemInfo?, Never>?
    /// Whether requests wait for the running probe, which is the case until the first one has answered.
    private var awaitsProbe = false

    /// How long the server may take to answer whether it's there.
    static let probeTimeout: TimeInterval = 5

    static let standardFields = [
        "Overview", "PrimaryImageAspectRatio", "DateCreated", "Genres", "ChildCount",
        "RecursiveItemCount", "Taglines", "Path",
    ]

    init(serverURL: URL, token: String? = nil, userId: String? = nil, identity: ClientIdentity = .current) {
        self.serverURL = serverURL
        self.token = token
        self.userId = userId
        self.identity = identity
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: configuration)
        let probeConfiguration = URLSessionConfiguration.ephemeral
        probeConfiguration.timeoutIntervalForRequest = Self.probeTimeout
        probeConfiguration.timeoutIntervalForResource = Self.probeTimeout
        self.probeSession = URLSession(configuration: probeConfiguration)
        self.cache = userId.map(ResponseCache.init)
    }

    /// Normalizes user input like `jellyfin.local:8096` into a base URL.
    static func normalizedServerURL(_ input: String) -> URL? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
            value = "https://" + value
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        if value.lowercased().hasSuffix("/web") {
            value.removeLast(4)
        }
        guard let url = URL(string: value), url.host != nil else { return nil }
        return url
    }

    var authorizationHeader: String {
        var parts = [
            "Client=\"\(ClientIdentity.clientName)\"",
            "Device=\"\(identity.deviceName.replacingOccurrences(of: "\"", with: ""))\"",
            "DeviceId=\"\(identity.deviceId)\"",
            "Version=\"\(identity.version)\"",
        ]
        if let token {
            parts.append("Token=\"\(token)\"")
        }
        return "MediaBrowser " + parts.joined(separator: ", ")
    }

    func setSession(token: String, userId: String) {
        self.token = token
        self.userId = userId
    }

    // MARK: - Request plumbing

    func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false)!
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + path
        let items = query.filter { $0.value != nil }
        components.queryItems = items.isEmpty ? nil : items
        // `+` is legal in a query but ASP.NET decodes it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                         contentType: String = "application/json") async throws -> Data {
        let url = url(path, query: query)
        try await checkReachable()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            guard tracksReachability, let code = (error as? URLError)?.code else {
                throw error
            }
            if Self.unreachableCodes.contains(code) {
                setOffline(true)
                throw APIError.offline
            }
            // Requests still waiting when the server was found missing are cancelled, and fail as offline too.
            if code == .cancelled, isOffline, !Task.isCancelled {
                throw APIError.offline
            }
            // A slow answer or a dropped connection doesn't mean the server is gone; asking it tells.
            if Self.unreliableCodes.contains(code), await checkReachability().value == nil {
                throw APIError.offline
            }
            throw error
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.http(0, nil)
        }
        // A reverse proxy answers on its own while the server behind it is down.
        if tracksReachability, Self.isGatewayFailure(http.statusCode) {
            setOffline(true)
            throw APIError.offline
        }
        setOffline(false)
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, String(data: data.prefix(300), encoding: .utf8))
        }
        return data
    }

    /// Fetches a page's data and saves it, or answers with the saved copy while the server can't be reached.
    ///
    /// - Returns: The data, and whether it is the saved copy.
    private func fetch(_ path: String, query: [URLQueryItem]) async throws -> (data: Data, isSaved: Bool) {
        let url = url(path, query: query)
        do {
            let data = try await request("GET", path, query: query)
            cache?.store(data, for: url)
            return (data, false)
        } catch APIError.offline {
            guard let saved = cache?.data(for: url) else {
                throw APIError.offline
            }
            return (saved, true)
        }
    }

    /// - Parameter saved: Whether to save the answer for browsing while the server can't be reached.
    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], saved: Bool = true, as type: T.Type = T.self) async throws -> T {
        if saved, cache != nil {
            return try decode(try await fetch(path, query: query).data)
        }
        return try decode(try await request("GET", path, query: query))
    }

    /// A list of items. While the server can't be reached, a saved list keeps only what plays without it,
    /// and a list that was never saved comes from the downloads, if they can tell.
    private func itemList(_ path: String, query: [URLQueryItem],
                          offline fallback: @escaping @Sendable (OfflineLibrary) -> [BaseItem]?) async throws -> ItemsResponse {
        do {
            let (data, isSaved) = try await fetch(path, query: query)
            let response: ItemsResponse = try decode(data)
            guard isSaved else {
                return response
            }
            return await offlineContent().filter(response)
        } catch APIError.offline {
            let library = await offlineContent()
            guard let items = fallback(library) else {
                throw APIError.offline
            }
            return ItemsResponse(items: items, totalRecordCount: items.count, startIndex: 0)
        }
    }

    private func offlineContent() async -> OfflineLibrary {
        guard let offlineLibrary else {
            return OfflineLibrary()
        }
        return await offlineLibrary()
    }

    private func send<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], json: Any? = nil, as type: T.Type = T.self) async throws -> T {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) }
        let data = try await request(method, path, query: query, body: body)
        return try decode(data)
    }

    private func send(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws {
        _ = try await request(method, path, query: query, body: body)
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JellyfinJSON.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }

    private var userQuery: URLQueryItem { URLQueryItem(name: "userId", value: userId) }

    // MARK: - Reachability

    /// Whether the server didn't answer the last request. Requests then fail right away, or get the saved answer.
    var isOffline: Bool {
        lock.withLock { _isOffline }
    }

    /// Asks the server whether it's there, without waiting long, and returns its info if it answered.
    /// Callers at the same time share one request.
    ///
    /// - Parameter blocking: Holds back other requests until the answer is in, so they don't wait for
    ///   a server that isn't there; used at launch.
    @discardableResult
    func checkReachability(blocking: Bool = false) -> Task<PublicSystemInfo?, Never> {
        lock.withLock {
            if let probe {
                return probe
            }
            let task = Task { [self] in
                let info = await runProbe()
                lock.withLock {
                    probe = nil
                    awaitsProbe = false
                }
                setOffline(info == nil)
                return info
            }
            probe = task
            awaitsProbe = awaitsProbe || blocking
            return task
        }
    }

    private func runProbe() async -> PublicSystemInfo? {
        var request = URLRequest(url: url("/System/Info/Public"), timeoutInterval: Self.probeTimeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await probeSession.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status)
        else {
            return nil
        }
        // A captive portal answers too, but not with the server's info.
        guard let info = try? JellyfinJSON.decoder.decode(PublicSystemInfo.self, from: data), info.id != nil else {
            return nil
        }
        return info
    }

    /// Waits for the probe at launch, then fails right away while the server can't be reached.
    private func checkReachable() async throws {
        let pending = lock.withLock { awaitsProbe ? probe : nil }
        if let pending {
            _ = await pending.value
        }
        if isOffline {
            throw APIError.offline
        }
    }

    /// Only a signed-in session goes offline; signing in reports its errors as they are.
    private var tracksReachability: Bool { userId != nil }

    private func setOffline(_ offline: Bool) {
        guard tracksReachability else {
            return
        }
        let changed = lock.withLock {
            defer { _isOffline = offline }
            return _isOffline != offline
        }
        guard changed else {
            return
        }
        if offline {
            // Requests still waiting would otherwise wait for their timeout; they fall back to saved answers.
            session.getAllTasks { tasks in
                tasks.forEach { $0.cancel() }
            }
        }
        onReachabilityChange?(offline)
    }

    /// Errors that leave no doubt that the server can't be reached.
    private static let unreachableCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff,
        .dataNotAllowed, .callIsActive, .cannotLoadFromNetwork,
    ]

    /// Errors that may also happen while the server is there, e.g. on a slow answer.
    private static let unreliableCodes: Set<URLError.Code> = [.timedOut, .networkConnectionLost, .secureConnectionFailed]

    /// Errors a reverse proxy or CDN answers with when the server behind it is down.
    private static func isGatewayFailure(_ status: Int) -> Bool {
        [502, 503, 504].contains(status) || (520...530).contains(status)
    }

    // MARK: - Server & authentication

    func publicSystemInfo() async throws -> PublicSystemInfo {
        try await get("/System/Info/Public", saved: false)
    }

    func publicUsers() async throws -> [UserDto] {
        try await get("/Users/Public", saved: false)
    }

    func authenticate(username: String, password: String) async throws -> AuthenticationResult {
        try await send("POST", "/Users/AuthenticateByName", json: ["Username": username, "Pw": password])
    }

    func quickConnectEnabled() async -> Bool {
        (try? await get("/QuickConnect/Enabled", saved: false, as: Bool.self)) ?? false
    }

    func quickConnectInitiate() async throws -> QuickConnectResult {
        try await send("POST", "/QuickConnect/Initiate", as: QuickConnectResult.self)
    }

    func quickConnectState(secret: String) async throws -> QuickConnectResult {
        try await get("/QuickConnect/Connect", query: [URLQueryItem(name: "secret", value: secret)], saved: false)
    }

    func authenticateWithQuickConnect(secret: String) async throws -> AuthenticationResult {
        try await send("POST", "/Users/AuthenticateWithQuickConnect", json: ["Secret": secret])
    }

    /// Signs another device in as this user, by the code it shows for Quick Connect.
    func authorizeQuickConnect(code: String) async throws {
        try await send("POST", "/QuickConnect/Authorize", query: [
            URLQueryItem(name: "code", value: code),
            userQuery,
        ])
    }

    func currentUser() async throws -> UserDto {
        try await get("/Users/Me", saved: false)
    }

    func logout() async {
        try? await send("POST", "/Sessions/Logout")
    }

    func reportCapabilities() async {
        #if os(watchOS)
        let mediaTypes = ["Audio"]
        #else
        let mediaTypes = ["Video", "Audio"]
        #endif
        let capabilities: [String: Any] = [
            "PlayableMediaTypes": mediaTypes,
            "SupportedCommands": [],
            "SupportsMediaControl": false,
            "SupportsPersistentIdentifier": true,
        ]
        let body = try? JSONSerialization.data(withJSONObject: capabilities)
        try? await send("POST", "/Sessions/Capabilities/Full", body: body)
    }

    // MARK: - Browsing

    func userViews() async throws -> [BaseItem] {
        let response: ItemsResponse = try await get("/UserViews", query: [userQuery])
        return response.items
    }

    func items(_ query: ItemQuery) async throws -> ItemsResponse {
        try await itemList("/Items", query: [userQuery] + query.queryItems) { $0.items(matching: query) }
    }

    /// The single-item endpoint always returns full details, including media sources and chapters.
    func item(_ id: String) async throws -> BaseItem {
        do {
            let (data, isSaved) = try await fetch("/Items/\(id)", query: [userQuery])
            let item: BaseItem = try decode(data)
            guard isSaved else {
                return item
            }
            return await offlineContent().updating(item)
        } catch APIError.offline {
            let library = await offlineContent()
            guard let item = library.item(id) else {
                throw APIError.offline
            }
            return item
        }
    }

    func resumeItems(limit: Int = 24, parentId: String? = nil) async throws -> [BaseItem] {
        try await itemList("/UserItems/Resume", query: [
            userQuery,
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "parentId", value: parentId),
            URLQueryItem(name: "mediaTypes", value: "Video"),
            URLQueryItem(name: "fields", value: Self.standardFields.joined(separator: ",")),
            URLQueryItem(name: "enableUserData", value: "true"),
            URLQueryItem(name: "enableTotalRecordCount", value: "false"),
        ]) { $0.resumable(limit: limit, parentId: parentId) }.items
    }

    func nextUp(limit: Int = 24, seriesId: String? = nil) async throws -> [BaseItem] {
        try await itemList("/Shows/NextUp", query: [
            userQuery,
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "seriesId", value: seriesId),
            URLQueryItem(name: "fields", value: Self.standardFields.joined(separator: ",")),
            URLQueryItem(name: "enableUserData", value: "true"),
            URLQueryItem(name: "enableResumable", value: "false"),
            URLQueryItem(name: "enableTotalRecordCount", value: "false"),
        ]) { _ in [] }.items
    }

    /// - Parameter groupItems: Whether episodes are grouped into their series; YouTube libraries list single videos.
    func latest(parentId: String, limit: Int = 20, groupItems: Bool = true) async throws -> [BaseItem] {
        do {
            let (data, isSaved) = try await fetch("/Items/Latest", query: [
                userQuery,
                URLQueryItem(name: "parentId", value: parentId),
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "groupItems", value: groupItems ? nil : "false"),
                URLQueryItem(name: "fields", value: Self.standardFields.joined(separator: ",")),
                URLQueryItem(name: "enableUserData", value: "true"),
            ])
            let items: [BaseItem] = try decode(data)
            guard isSaved else {
                return items
            }
            return await offlineContent().filter(items)
        } catch APIError.offline {
            return []
        }
    }

    func seasons(seriesId: String) async throws -> [BaseItem] {
        try await itemList("/Shows/\(seriesId)/Seasons", query: [
            userQuery,
            URLQueryItem(name: "fields", value: "Overview,ChildCount,RecursiveItemCount"),
            URLQueryItem(name: "enableUserData", value: "true"),
        ]) { $0.seasons(of: seriesId) }.items
    }

    func episodes(seriesId: String, seasonId: String? = nil) async throws -> [BaseItem] {
        try await itemList("/Shows/\(seriesId)/Episodes", query: [
            userQuery,
            URLQueryItem(name: "seasonId", value: seasonId),
            URLQueryItem(name: "fields", value: (Self.standardFields + ["MediaStreams"]).joined(separator: ",")),
            URLQueryItem(name: "enableUserData", value: "true"),
        ]) { $0.episodes(seriesId: seriesId, seasonId: seasonId) }.items
    }

    func genres(parentId: String) async throws -> [BaseItem] {
        let response: ItemsResponse = try await get("/Genres", query: [
            userQuery,
            URLQueryItem(name: "parentId", value: parentId),
            URLQueryItem(name: "sortBy", value: "SortName"),
        ])
        return response.items
    }

    // MARK: - Music

    /// Artists with albums of their own, as opposed to every artist that appears on a song.
    func albumArtists(_ query: ItemQuery) async throws -> ItemsResponse {
        try await itemList("/Artists/AlbumArtists", query: [userQuery] + query.queryItems) { $0.albumArtists(matching: query) }
    }

    /// Songs similar to a song, album, artist, or playlist, which Jellyfin calls an Instant Mix.
    func instantMix(itemId: String, limit: Int = 100) async throws -> [BaseItem] {
        try await itemList("/Items/\(itemId)/InstantMix", query: [
            userQuery,
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fields", value: Self.standardFields.joined(separator: ",")),
            URLQueryItem(name: "enableUserData", value: "true"),
        ]) { _ in nil }.items
    }

    /// The songs of a playlist in their order, each with its `playlistItemId`.
    func playlistItems(_ playlistId: String, fields: [String] = standardFields) async throws -> [BaseItem] {
        try await itemList("/Playlists/\(playlistId)/Items", query: [
            userQuery,
            URLQueryItem(name: "fields", value: fields.joined(separator: ",")),
            URLQueryItem(name: "enableUserData", value: "true"),
        ]) { _ in nil }.items
    }

    func playlistInfo(_ playlistId: String) async throws -> PlaylistInfo {
        try await get("/Playlists/\(playlistId)")
    }

    /// Returns the ID of the new playlist.
    func createPlaylist(name: String, itemIds: [String], isPublic: Bool) async throws -> String {
        let result: PlaylistCreationResult = try await send("POST", "/Playlists", json: [
            "Name": name,
            "Ids": itemIds,
            "UserId": userId ?? "",
            "MediaType": "Audio",
            "IsPublic": isPublic,
        ])
        return result.id
    }

    func updatePlaylist(_ playlistId: String, name: String, isPublic: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["Name": name, "IsPublic": isPublic])
        try await send("POST", "/Playlists/\(playlistId)", body: body)
    }

    func addToPlaylist(_ playlistId: String, itemIds: [String]) async throws {
        try await send("POST", "/Playlists/\(playlistId)/Items", query: [
            userQuery,
            URLQueryItem(name: "ids", value: itemIds.joined(separator: ",")),
        ])
    }

    func removeFromPlaylist(_ playlistId: String, entryIds: [String]) async throws {
        try await send("DELETE", "/Playlists/\(playlistId)/Items", query: [
            URLQueryItem(name: "entryIds", value: entryIds.joined(separator: ",")),
        ])
    }

    func movePlaylistItem(_ playlistId: String, entryId: String, to index: Int) async throws {
        try await send("POST", "/Playlists/\(playlistId)/Items/\(entryId)/Move/\(index)")
    }

    /// Deletes an item from the server; for playlists, only the playlist, not its songs.
    func deleteItem(_ itemId: String) async throws {
        try await send("DELETE", "/Items/\(itemId)")
    }

    func lyrics(itemId: String) async throws -> [LyricLine] {
        let response: LyricsResponse = try await get("/Audio/\(itemId)/Lyrics")
        return response.lyrics ?? []
    }

    // MARK: - User data

    func setPlayed(_ itemId: String, played: Bool) async throws -> UserItemData {
        try await send(played ? "POST" : "DELETE", "/UserPlayedItems/\(itemId)", query: [userQuery], as: UserItemData.self)
    }

    func setFavorite(_ itemId: String, favorite: Bool) async throws -> UserItemData {
        try await send(favorite ? "POST" : "DELETE", "/UserFavoriteItems/\(itemId)", query: [userQuery], as: UserItemData.self)
    }

    func userData(_ itemId: String) async throws -> UserItemData {
        try await get("/UserItems/\(itemId)/UserData", query: [userQuery], saved: false)
    }

    func updateUserData(_ itemId: String, _ update: UserDataUpdate) async throws {
        let body = try JellyfinJSON.encoder.encode(update)
        try await send("POST", "/UserItems/\(itemId)/UserData", query: [userQuery], body: body)
    }

    // MARK: - Playback

    /// - Parameters:
    ///   - transcode: Asks for an HLS stream AVPlayer can decode instead of the original file.
    ///     The server then returns a `transcodingUrl` on the media source.
    ///   - audioStreamIndex: The audio track to transcode. Without it, the server picks the default.
    func playbackInfo(itemId: String, mediaSourceId: String? = nil, transcode: Bool = false, audioStreamIndex: Int? = nil) async throws -> PlaybackInfoResponse {
        var body: [String: Any] = [
            "UserId": userId ?? "",
            "EnableDirectPlay": !transcode,
            "EnableDirectStream": false,
            "EnableTranscoding": transcode,
            "MaxStreamingBitrate": 2_000_000_000,
            "DeviceProfile": transcode ? Self.transcodingProfile : Self.directPlayProfile,
        ]
        if let mediaSourceId {
            body["MediaSourceId"] = mediaSourceId
        }
        if transcode {
            body["AudioStreamIndex"] = audioStreamIndex
            // The app renders subtitles itself, so none may be burned into the video.
            body["SubtitleStreamIndex"] = -1
        }
        return try await send("POST", "/Items/\(itemId)/PlaybackInfo", query: [
            userQuery,
            URLQueryItem(name: "mediaSourceId", value: mediaSourceId),
            URLQueryItem(name: "enableDirectPlay", value: String(!transcode)),
            URLQueryItem(name: "enableDirectStream", value: "false"),
            URLQueryItem(name: "enableTranscoding", value: String(transcode)),
            URLQueryItem(name: "autoOpenLiveStream", value: "true"),
        ], json: body)
    }

    /// A device profile for AVPlayer that only accepts HLS from the server. Video and audio
    /// streams AVPlayer decodes are copied as they are; everything else becomes H.264 and AAC.
    static let transcodingProfile: [String: Any] = [
        "Name": "JellyJelly Transcoding",
        "MaxStreamingBitrate": 2_000_000_000,
        "MaxStaticBitrate": 2_000_000_000,
        "DirectPlayProfiles": [],
        "TranscodingProfiles": [[
            "Type": "Video",
            "Context": "Streaming",
            "Protocol": "hls",
            // Fragmented MP4, since AVPlayer doesn't accept HEVC in MPEG-TS segments.
            "Container": "mp4",
            "VideoCodec": "h264,hevc",
            "AudioCodec": "aac,ac3,eac3,mp3,alac",
            "MaxAudioChannels": "6",
            "MinSegments": 1,
            "BreakOnNonKeyFrames": true,
        ]],
        "ContainerProfiles": [],
        "CodecProfiles": [],
        "SubtitleProfiles": ["srt", "subrip", "ass", "ssa", "vtt", "webvtt"].map { ["Format": $0, "Method": "External"] },
    ]

    /// A device profile that claims support for every container and codec, so the
    /// server always offers the untouched file. Decoding happens locally.
    static let directPlayProfile: [String: Any] = [
        "Name": "JellyJelly Direct Play",
        "MaxStreamingBitrate": 2_000_000_000,
        "MaxStaticBitrate": 2_000_000_000,
        "DirectPlayProfiles": [["Type": "Video"], ["Type": "Audio"]],
        "TranscodingProfiles": [],
        "ContainerProfiles": [],
        "CodecProfiles": [],
        "SubtitleProfiles": [
            ["Format": "srt", "Method": "External"],
            ["Format": "subrip", "Method": "External"],
            ["Format": "ass", "Method": "External"],
            ["Format": "ssa", "Method": "External"],
            ["Format": "vtt", "Method": "External"],
            ["Format": "webvtt", "Method": "External"],
            ["Format": "srt", "Method": "Embed"],
            ["Format": "subrip", "Method": "Embed"],
            ["Format": "ass", "Method": "Embed"],
            ["Format": "ssa", "Method": "Embed"],
            ["Format": "vtt", "Method": "Embed"],
            ["Format": "webvtt", "Method": "Embed"],
            ["Format": "mov_text", "Method": "Embed"],
            ["Format": "pgs", "Method": "Embed"],
            ["Format": "pgssub", "Method": "Embed"],
            ["Format": "dvdsub", "Method": "Embed"],
            ["Format": "dvbsub", "Method": "Embed"],
        ],
    ]

    /// Asks the server how to stream a song: the original file if AVPlayer can play it within the
    /// bitrate limit, otherwise an AAC stream over HLS.
    ///
    /// - Parameters:
    ///   - maxBitrate: The highest bitrate to stream; `nil` for the original quality.
    ///   - forceTranscoding: Skips the original file, after AVPlayer failed to open it.
    func audioPlaybackInfo(itemId: String, maxBitrate: Int?, forceTranscoding: Bool = false) async throws -> PlaybackInfoResponse {
        var profile = Self.audioProfile
        let limit = maxBitrate ?? 2_000_000_000
        profile["MaxStreamingBitrate"] = limit
        profile["MaxStaticMusicBitrate"] = limit
        profile["MusicStreamingTranscodingBitrate"] = maxBitrate ?? 320_000
        let body: [String: Any] = [
            "UserId": userId ?? "",
            "EnableDirectPlay": !forceTranscoding,
            "EnableDirectStream": false,
            "EnableTranscoding": true,
            "MaxStreamingBitrate": limit,
            "DeviceProfile": profile,
        ]
        return try await send("POST", "/Items/\(itemId)/PlaybackInfo", query: [
            userQuery,
            URLQueryItem(name: "enableDirectPlay", value: String(!forceTranscoding)),
            URLQueryItem(name: "enableDirectStream", value: "false"),
            URLQueryItem(name: "enableTranscoding", value: "true"),
        ], json: body)
    }

    /// Audio AVPlayer decodes natively plays as it is; everything else becomes AAC.
    static let audioProfile: [String: Any] = [
        "Name": "JellyJelly Music",
        "DirectPlayProfiles": [
            ["Type": "Audio", "Container": "mp3", "AudioCodec": "mp3"],
            ["Type": "Audio", "Container": "aac", "AudioCodec": "aac"],
            ["Type": "Audio", "Container": "m4a,m4b,mp4,mov", "AudioCodec": "aac,alac,mp3,flac"],
            ["Type": "Audio", "Container": "flac", "AudioCodec": "flac"],
            ["Type": "Audio", "Container": "wav"],
            ["Type": "Audio", "Container": "aiff,aif"],
            ["Type": "Audio", "Container": "caf"],
        ],
        "TranscodingProfiles": [[
            "Type": "Audio",
            "Context": "Streaming",
            "Protocol": "hls",
            "Container": "ts",
            "AudioCodec": "aac",
            "MaxAudioChannels": "2",
            "MinSegments": 1,
            "BreakOnNonKeyFrames": true,
        ]],
        "ContainerProfiles": [],
        "CodecProfiles": [],
        "SubtitleProfiles": [],
    ]

    func mediaSegments(itemId: String) async throws -> [MediaSegment] {
        let response: SegmentsResponse = try await get("/MediaSegments/\(itemId)", saved: false)
        return response.items
    }

    func reportPlaybackStart(_ report: PlaybackReport) async {
        try? await send("POST", "/Sessions/Playing", body: try? JellyfinJSON.encoder.encode(report))
    }

    func reportPlaybackProgress(_ report: PlaybackReport) async {
        try? await send("POST", "/Sessions/Playing/Progress", body: try? JellyfinJSON.encoder.encode(report))
    }

    /// Returns whether the server received the report.
    @discardableResult
    func reportPlaybackStopped(_ report: PlaybackReport) async -> Bool {
        (try? await send("POST", "/Sessions/Playing/Stopped", body: try? JellyfinJSON.encoder.encode(report))) != nil
    }

    /// Sends the stop report synchronously; only for app termination.
    func reportPlaybackStoppedBlocking(_ report: PlaybackReport, timeout: TimeInterval) {
        var request = URLRequest(url: url("/Sessions/Playing/Stopped"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = try? JellyfinJSON.encoder.encode(report)
        request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let done = DispatchSemaphore(value: 0)
        // The completion runs on the session's delegate queue, never the waiting main thread.
        session.dataTask(with: request) { _, _, _ in
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout)
    }

    /// Ends the server's transcoding of a play session, which would otherwise run on until it times out.
    func stopTranscoding(playSessionId: String) async {
        try? await send("DELETE", "/Videos/ActiveEncodings", query: [
            URLQueryItem(name: "deviceId", value: identity.deviceId),
            URLQueryItem(name: "playSessionId", value: playSessionId),
        ])
    }

    /// Saves a log in the server's log folder, which its dashboard lists under Logs.
    ///
    /// - Returns: The name the server gave the file.
    func uploadClientLog(_ text: String) async throws -> String {
        let data = try await request("POST", "/ClientLog/Document", body: Data(text.utf8), contentType: "text/plain")
        let response: ClientLogResponse = try decode(data)
        return response.fileName ?? ""
    }

    /// The session the server keeps for this device, used to verify the play method.
    func ownSession() async throws -> SessionInfo? {
        let sessions: [SessionInfo] = try await get("/Sessions", query: [URLQueryItem(name: "deviceId", value: identity.deviceId)], saved: false)
        return sessions.first { $0.nowPlayingItem != nil } ?? sessions.first
    }

    // MARK: - URLs

    /// The original file, served byte-for-byte. `static=true` disables any server-side processing.
    func directStreamURL(itemId: String, mediaSource: MediaSource, playSessionId: String?) -> URL {
        url("/Videos/\(itemId)/stream", query: [
            URLQueryItem(name: "static", value: "true"),
            URLQueryItem(name: "mediaSourceId", value: mediaSource.id),
            URLQueryItem(name: "playSessionId", value: playSessionId),
            URLQueryItem(name: "deviceId", value: identity.deviceId),
            URLQueryItem(name: "ApiKey", value: token),
        ])
    }

    /// The original audio file, served byte-for-byte.
    func audioStreamURL(itemId: String, mediaSource: MediaSource, playSessionId: String?) -> URL {
        url("/Audio/\(itemId)/stream", query: [
            URLQueryItem(name: "static", value: "true"),
            URLQueryItem(name: "mediaSourceId", value: mediaSource.id),
            URLQueryItem(name: "playSessionId", value: playSessionId),
            URLQueryItem(name: "deviceId", value: identity.deviceId),
            URLQueryItem(name: "ApiKey", value: token),
        ])
    }

    /// A `transcodingUrl` from playback info, which is relative to the server and already carries the access token.
    func transcodingURL(_ relative: String) -> URL? {
        var base = serverURL.absoluteString
        if base.hasSuffix("/") {
            base.removeLast()
        }
        return URL(string: base + (relative.hasPrefix("/") ? relative : "/" + relative))
    }

    /// The original file as an attachment. Requires the user's "Allow media downloading" permission.
    func downloadURL(itemId: String) -> URL {
        url("/Items/\(itemId)/Download", query: [
            URLQueryItem(name: "ApiKey", value: token),
        ])
    }

    func subtitleURL(itemId: String, mediaSourceId: String, streamIndex: Int, format: String) -> URL {
        url("/Videos/\(itemId)/\(mediaSourceId)/Subtitles/\(streamIndex)/0/Stream.\(format)", query: [
            URLQueryItem(name: "ApiKey", value: token),
        ])
    }

    func imageURL(itemId: String, type: String, tag: String?, maxWidth: Int? = nil, index: Int? = nil) -> URL {
        var path = "/Items/\(itemId)/Images/\(type)"
        if let index {
            path += "/\(index)"
        }
        return url(path, query: [
            URLQueryItem(name: "maxWidth", value: maxWidth.map(String.init)),
            URLQueryItem(name: "quality", value: "90"),
            URLQueryItem(name: "tag", value: tag),
        ])
    }

    func userImageURL(userId: String, tag: String?) -> URL {
        url("/UserImage", query: [
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "tag", value: tag),
        ])
    }

    func trickplayTileURL(itemId: String, mediaSourceId: String, width: Int, index: Int) -> URL {
        url("/Videos/\(itemId)/Trickplay/\(width)/\(index).jpg", query: [
            URLQueryItem(name: "mediaSourceId", value: mediaSourceId),
            URLQueryItem(name: "ApiKey", value: token),
        ])
    }
}

/// Parameters for `GET /Items`.
struct ItemQuery: Sendable {
    var parentId: String?
    var includeItemTypes: [String] = []
    var excludeItemTypes: [String] = []
    var ids: [String] = []
    /// Songs or albums an artist performs on.
    var artistIds: [String] = []
    /// Albums released under an artist's name.
    var albumArtistIds: [String] = []
    var mediaTypes: [String] = []
    var recursive = true
    var sortBy: [String] = ["SortName"]
    var sortOrder: [String] = ["Ascending"]
    var filters: [String] = []
    var isPlayed: Bool?
    var isFavorite: Bool?
    var genres: [String] = []
    var searchTerm: String?
    var nameStartsWith: String?
    var startIndex = 0
    var limit: Int?
    var fields: [String] = JellyfinClient.standardFields
    var enableTotalRecordCount = true

    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "parentId", value: parentId),
            URLQueryItem(name: "recursive", value: recursive ? "true" : "false"),
            URLQueryItem(name: "sortBy", value: sortBy.joined(separator: ",")),
            URLQueryItem(name: "sortOrder", value: sortOrder.joined(separator: ",")),
            URLQueryItem(name: "startIndex", value: String(startIndex)),
            URLQueryItem(name: "limit", value: limit.map(String.init)),
            URLQueryItem(name: "fields", value: fields.joined(separator: ",")),
            URLQueryItem(name: "enableUserData", value: "true"),
            URLQueryItem(name: "enableTotalRecordCount", value: enableTotalRecordCount ? "true" : "false"),
            URLQueryItem(name: "isPlayed", value: isPlayed.map { $0 ? "true" : "false" }),
            URLQueryItem(name: "isFavorite", value: isFavorite.map { $0 ? "true" : "false" }),
            URLQueryItem(name: "searchTerm", value: searchTerm),
            URLQueryItem(name: "nameStartsWith", value: nameStartsWith),
        ]
        if !includeItemTypes.isEmpty {
            items.append(URLQueryItem(name: "includeItemTypes", value: includeItemTypes.joined(separator: ",")))
        }
        if !excludeItemTypes.isEmpty {
            items.append(URLQueryItem(name: "excludeItemTypes", value: excludeItemTypes.joined(separator: ",")))
        }
        if !ids.isEmpty {
            items.append(URLQueryItem(name: "ids", value: ids.joined(separator: ",")))
        }
        if !artistIds.isEmpty {
            items.append(URLQueryItem(name: "artistIds", value: artistIds.joined(separator: ",")))
        }
        if !albumArtistIds.isEmpty {
            items.append(URLQueryItem(name: "albumArtistIds", value: albumArtistIds.joined(separator: ",")))
        }
        if !mediaTypes.isEmpty {
            items.append(URLQueryItem(name: "mediaTypes", value: mediaTypes.joined(separator: ",")))
        }
        if !filters.isEmpty {
            items.append(URLQueryItem(name: "filters", value: filters.joined(separator: ",")))
        }
        if !genres.isEmpty {
            items.append(URLQueryItem(name: "genres", value: genres.joined(separator: "|")))
        }
        return items
    }
}
