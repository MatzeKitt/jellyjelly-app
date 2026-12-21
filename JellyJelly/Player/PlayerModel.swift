#if os(macOS)
import AppKit
#else
import UIKit
#endif
import AVFoundation
import MediaPlayer
import Observation

@MainActor
@Observable
final class PlayerModel {
    enum Phase: Equatable {
        case loading
        case playing
        case failed(String)
    }

    struct PlayPauseFlash: Identifiable, Equatable {
        /// New with every press, so that pressing again shows the icon anew.
        var id = UUID()
        /// Whether the press paused the video, rather than played it.
        var isPaused: Bool
    }

    /// How long the player waits for data before it shows that it does.
    static let bufferingIndicatorDelay: TimeInterval = 0.3
    /// How long the icon of play or pause takes to fade out after pressing either.
    static let playPauseFlashDuration: TimeInterval = 0.15

    struct ChapterMark: Identifiable, Hashable {
        var id: Double { start }
        var start: Double
        var name: String
    }

    // MARK: Content

    private(set) var item: BaseItem
    private(set) var queue: [BaseItem]
    private(set) var mediaSource: MediaSource?
    private(set) var playSessionId: String?
    /// The server's HLS stream while it transcodes the file for AVPlayer; `nil` for Direct Play.
    private(set) var transcodingURL: URL?
    /// The downloaded copy being played, if any.
    private(set) var offlineCopy: OfflineCopy?
    private(set) var chapters: [ChapterMark] = []
    private(set) var segments: [MediaSegment] = []

    // MARK: Playback state

    private(set) var phase: Phase = .loading
    private(set) var engineKind: EngineKind?
    private(set) var engineReason = ""
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPaused = false
    private(set) var isBuffering = true {
        didSet {
            if isBuffering != oldValue {
                updateBufferingIndicator()
            }
        }
    }
    /// Whether to show that the player waits for data: only once it has waited a moment, so that the short waits after
    /// pressing play or skipping don't flash it.
    private(set) var showsBufferingIndicator = false
    private(set) var bufferProgress: Double?
    private(set) var bufferedAhead: Double = 0
    private(set) var bufferHistory: [Double] = []
    /// The icon of play or pause, shown for a moment after pressing either.
    private(set) var playPauseFlash: PlayPauseFlash?
    private(set) var rate: Double = 1
    private(set) var isMuted = false
    var volume: Double {
        didSet {
            engine?.setVolume(volume)
            app.settings.volume = volume
        }
    }

    private(set) var audioOptions: [TrackOption] = []
    private(set) var subtitleOptions: [TrackOption] = []
    private(set) var subtitleText: String?
    private(set) var activeSegment: MediaSegment?
    private(set) var upNext: BaseItem?
    private(set) var upNextDismissed = false

    // MARK: UI state

    var showStats: Bool
    private(set) var controlsVisible = true
    var isInteractingWithControls = false
    private(set) var isFullScreen = false
    /// The video plays in a floating window while the main window is free for browsing.
    private(set) var isPictureInPicture = false
    /// On touch screens, the video plays small in the lower corner while the app is free for browsing.
    private(set) var isMiniPlayer = false
    private(set) var statsSections: [StatSection] = []
    private(set) var serverPlayMethod: String?
    private(set) var serverTranscoding: TranscodingInfo?

    private(set) var engine: PlaybackEngine?

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private let client: JellyfinClient
    @ObservationIgnored private var startAt: Double
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var hideControlsTask: Task<Void, Never>?
    @ObservationIgnored private var bufferingIndicatorTask: Task<Void, Never>?
    @ObservationIgnored private var playPauseFlashTask: Task<Void, Never>?
    #if os(macOS)
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var workspaceObserver: NSObjectProtocol?
    #endif
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var appSubtitles: [Int: SubtitleCues] = [:]
    @ObservationIgnored private var appSubtitleIndex: Int?
    @ObservationIgnored private var skippedSegments: Set<String> = []
    @ObservationIgnored private var lastReportedPosition: Double = -1
    @ObservationIgnored private var hasReportedStart = false
    @ObservationIgnored private var hasEnded = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var triedFallback = false
    /// The audio track the server transcodes, since the HLS stream only carries that one.
    @ObservationIgnored private var transcodedAudioIndex: Int?
    @ObservationIgnored private var transcodingReason = ""
    @ObservationIgnored private var windowObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var reportChain: Task<Void, Never>?
    @ObservationIgnored private var trickplayCache: [Int: CGImage] = [:]
    /// Picture in picture was entered on switching to another app, so returning to the app ends it.
    @ObservationIgnored private var isAutomaticPictureInPicture = false
    @ObservationIgnored private var audioRouteMonitor: AudioRouteMonitor?
    /// When the player started waiting for data, to log how long it waited.
    @ObservationIgnored private var bufferingSince: Date?
    /// The position at the last check, which should move while the video plays.
    @ObservationIgnored private var watchedPosition: Double = -1
    @ObservationIgnored private var stuckSeconds = 0
    @ObservationIgnored private var waitingSeconds = 0
    #if os(macOS)
    @ObservationIgnored private var pictureInPicture: PictureInPictureWindow?
    @ObservationIgnored private weak var mainWindow: NSWindow?
    #else
    @ObservationIgnored private var pictureInPicture: SystemPictureInPicture?
    /// One player and layer for every item, so picture in picture carries on into the next video.
    @ObservationIgnored private let sharedPlayer = AVPlayer()
    @ObservationIgnored private let sharedPlayerView = PlayerLayerView()
    #endif

    init(app: AppModel, client: JellyfinClient, item: BaseItem, queue: [BaseItem], startAt: Double) {
        self.app = app
        self.client = client
        self.item = item
        self.queue = queue
        self.startAt = startAt
        self.volume = app.settings.volume
        self.showStats = app.settings.showStatsOnStart
    }

    var title: String { item.displayName }

    var subtitle: String? {
        if item.isEpisode {
            let parts = [item.seriesName, app.isYouTube(item) ? nil : item.episodeLabel].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        return item.productionYear.map(String.init)
    }

    var remaining: Double { max(0, duration - position) }

    // MARK: - Lifecycle

    func start() {
        #if os(macOS)
        installKeyMonitor()
        #else
        setUpPictureInPicture()
        AudioSession.activate(for: .video)
        #endif
        beginLog()
        audioRouteMonitor = AudioRouteMonitor()
        observeWindow()
        configureRemoteCommands()
        #if os(macOS)
        if app.settings.openPlayerFullScreen, let window = NSApp.mainWindow, !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        #endif
        tasks.append(Task { await load() })
        tasks.append(Task { await reportLoop() })
        tasks.append(Task { await statsLoop() })
        updateBufferingIndicator()
        userActivity()
    }

    private func load() async {
        phase = .loading
        isBuffering = true
        if let copy = app.downloads.offlineCopy(of: item.id), let source = copy.mediaSource {
            // Downloaded: play the local file right away, without waiting for the server.
            offlineCopy = copy
            var details = copy.record.item
            details.userData = item.userData ?? details.userData
            apply(details)
            segments = copy.record.segments
            mediaSource = source
            logSource(source)
            startEngine(for: source, preferMPV: false)
            updateNowPlaying()
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let details = try await client.item(item.id)
            guard isCurrentLoad(generation) else {
                return
            }
            apply(details)

            var source = details.primaryMediaSource
            let info = try? await client.playbackInfo(itemId: details.id, mediaSourceId: source?.id)
            guard isCurrentLoad(generation) else {
                return
            }
            if let info {
                playSessionId = info.playSessionId
                if let first = info.mediaSources?.first(where: { $0.id == source?.id }) ?? info.mediaSources?.first {
                    source = first
                }
            }
            guard let source else {
                fail(String(localized: "This item has no playable file."))
                return
            }
            mediaSource = source
            if info == nil {
                note("The server sent no playback info, so the item's own file plays", level: .warning)
            }
            logSource(source)
            if let reason = reasonToTranscode(source) {
                transcodingReason = reason
                await startTranscoding()
                guard isCurrentLoad(generation) else {
                    return
                }
            } else {
                startEngine(for: source, preferMPV: false)
            }
            updateNowPlaying()
            Task {
                let loaded = (try? await client.mediaSegments(itemId: details.id)) ?? []
                if isCurrentLoad(generation) {
                    segments = loaded
                }
            }
        } catch {
            if isCurrentLoad(generation) {
                fail(error.localizedDescription)
            }
        }
    }

    /// A load that finishes after the player closed or moved on to another item must not start an engine,
    /// or its video would keep playing without any controls.
    private func isCurrentLoad(_ generation: Int) -> Bool {
        !closed && generation == loadGeneration
    }

    private func apply(_ details: BaseItem) {
        item = details
        chapters = (details.chapters ?? []).compactMap { chapter in
            guard let start = chapter.startPositionTicks else {
                return nil
            }
            return ChapterMark(start: start.tickSeconds, name: chapter.name ?? "")
        }
        if let ticks = details.runTimeTicks {
            duration = ticks.tickSeconds
        }
    }

    private func startEngine(for source: MediaSource, preferMPV: Bool) {
        guard !closed else {
            return
        }
        engine?.stop()
        let (engine, reason) = makeEngine(for: source, preferMPV: preferMPV)
        self.engine = engine
        engineKind = engine.kind
        engineReason = reason
        let method = if offlineCopy != nil {
            "the downloaded file"
        } else if transcodingURL != nil {
            "server transcoding (\(transcodingReason))"
        } else {
            "Direct Play"
        }
        note("Starting \(engine.kind.rawValue) (\(reason)) with \(method)" + (startAt > 0 ? " at \(Self.logTime(startAt))" : ""))
        bufferingSince = Date()
        engine.onEvent = { [weak self] event in
            self?.handle(event)
        }

        let streamURL = offlineCopy?.fileURL ?? transcodingURL ?? client.directStreamURL(itemId: item.id, mediaSource: source, playSessionId: playSessionId)
        var external: [ExternalSubtitle] = []
        if engine.rendersSubtitles {
            for stream in source.mediaStreams ?? [] where stream.type == "Subtitle" && stream.isExternal == true {
                guard let index = stream.index else {
                    continue
                }
                let format = Self.subtitleFormat(stream.codec)
                let url: URL
                if let offlineCopy {
                    guard let local = offlineCopy.subtitleURL(streamIndex: index, format: format) else {
                        continue
                    }
                    url = local
                } else {
                    url = client.subtitleURL(itemId: item.id, mediaSourceId: source.id, streamIndex: index, format: format)
                }
                external.append(ExternalSubtitle(
                    url: url,
                    title: stream.displayTitle ?? stream.title ?? String(localized: "External"),
                    language: stream.language,
                    isDefault: stream.isDefault ?? false
                ))
            }
        }
        let settings = app.settings
        engine.load(PlaybackSource(
            url: streamURL,
            headers: ["Authorization": client.authorizationHeader],
            startAt: startAt,
            externalSubtitles: external,
            bufferAheadSeconds: settings.bufferAheadSeconds,
            cacheSizeMB: settings.cacheSizeMB,
            prebufferSeconds: settings.prebufferSeconds,
            hardwareDecoding: settings.hardwareDecoding,
            preferredAudioLanguage: settings.preferredAudioLanguage,
            preferredSubtitleLanguage: settings.preferredSubtitleLanguage,
            subtitlesEnabled: settings.subtitlesEnabled,
            volume: volume,
            isTranscoded: offlineCopy == nil && transcodingURL != nil
        ))
        engine.setSubtitleScale(settings.subtitleScale)
        if rate != 1 {
            engine.setRate(rate)
        }
        refreshTracks()
        #if os(macOS)
        pictureInPicture?.setVideoAspectRatio(videoAspectRatio)
        #endif
    }

    /// Width over height of the video stream, as reported by the server.
    var videoAspectRatio: CGFloat {
        guard let video = mediaSource?.mediaStreams?.first(where: { $0.type == "Video" }),
              let width = video.width, let height = video.height, width > 0, height > 0
        else {
            return 16 / 9
        }
        return min(max(CGFloat(width) / CGFloat(height), 0.5), 3)
    }

    private func makeEngine(for source: MediaSource, preferMPV: Bool) -> (PlaybackEngine, String) {
        #if os(macOS)
        if transcodingURL != nil {
            return (AVPlayerEngine(), String(localized: "\(transcodingReason); the server transcodes"))
        }
        let native = AVPlayerEngine.canPlay(source)
        let preference = preferMPV ? .mpv : app.settings.enginePreference
        switch preference {
        case .avPlayer:
            return (AVPlayerEngine(), String(localized: "Selected in settings"))
        case .mpv:
            if let mpv = MPVEngine() {
                return (mpv, preferMPV ? String(localized: "AVPlayer could not open the file") : String(localized: "Selected in settings"))
            }
            return (AVPlayerEngine(), String(localized: "mpv is not installed"))
        case .automatic:
            if native {
                return (AVPlayerEngine(), String(localized: "Native container and codecs"))
            }
            if let mpv = MPVEngine() {
                return (mpv, String(localized: "\((source.container ?? String(localized: "file")).uppercased()) needs FFmpeg decoding"))
            }
            return (AVPlayerEngine(), String(localized: "mpv is not installed; trying AVPlayer"))
        }
        #else
        let engine = AVPlayerEngine(player: sharedPlayer, view: sharedPlayerView)
        if transcodingURL != nil {
            return (engine, String(localized: "\(transcodingReason); the server transcodes"))
        }
        return (engine, AVPlayerEngine.canPlay(source) ? String(localized: "Native container and codecs") : String(localized: "Trying AVPlayer"))
        #endif
    }

    /// Why the server has to transcode the file, or `nil` if it plays as it is.
    /// Only when transcoding is allowed and neither AVPlayer nor mpv can decode the file.
    private func reasonToTranscode(_ source: MediaSource) -> String? {
        guard app.settings.transcodingEnabled, offlineCopy == nil, !PlaybackSupport.hasMPV, !AVPlayerEngine.canPlay(source) else {
            return nil
        }
        #if os(macOS)
        return String(localized: "mpv is not installed")
        #else
        return String(localized: "AVPlayer can't decode the file")
        #endif
    }

    /// Asks the server to transcode the current file into HLS and plays that with AVPlayer.
    ///
    /// - Parameter audioStreamIndex: The audio track to transcode. Without it, the preferred language or the server's default.
    private func startTranscoding(audioStreamIndex: Int? = nil) async {
        guard let source = mediaSource else {
            return
        }
        let generation = loadGeneration
        let requestedAudio = audioStreamIndex ?? preferredAudioStreamIndex(in: source)
        do {
            let info = try await client.playbackInfo(itemId: item.id, mediaSourceId: source.id, transcode: true, audioStreamIndex: requestedAudio)
            guard isCurrentLoad(generation) else {
                return
            }
            guard let transcoded = info.mediaSources?.first(where: { $0.id == source.id }) ?? info.mediaSources?.first,
                  let url = transcoded.transcodingUrl.flatMap(client.transcodingURL)
            else {
                fail(String(localized: "The server didn't offer a transcoded stream. In Jellyfin, check that your user may play media that requires transcoding."))
                return
            }
            playSessionId = info.playSessionId ?? playSessionId
            // The address names the codecs and the reasons to transcode.
            note("The server transcodes at \(transcoded.transcodingUrl ?? "?")")
            transcodingURL = url
            transcodedAudioIndex = requestedAudio ?? transcoded.defaultAudioStreamIndex
            startEngine(for: source, preferMPV: false)
        } catch {
            if isCurrentLoad(generation) {
                fail(error.localizedDescription)
            }
        }
    }

    private func preferredAudioStreamIndex(in source: MediaSource) -> Int? {
        let language = app.settings.preferredAudioLanguage
        guard !language.isEmpty else {
            return nil
        }
        return source.mediaStreams?.first { $0.type == "Audio" && ($0.language ?? "").hasPrefix(language) }?.index
    }

    /// The transcoded stream only carries one audio track, so another one needs a new stream from the server.
    private func switchTranscodedAudio(to index: Int) {
        guard index != transcodedAudioIndex else {
            return
        }
        // Stopped first, so the old stream ending doesn't count as a failure.
        engine?.stop()
        engine = nil
        startAt = position
        phase = .loading
        isBuffering = true
        let previousSession = playSessionId
        tasks.append(Task {
            if let previousSession {
                await client.stopTranscoding(playSessionId: previousSession)
            }
            await startTranscoding(audioStreamIndex: index)
        })
    }

    static func subtitleFormat(_ codec: String?) -> String {
        switch (codec ?? "").lowercased() {
        case "subrip", "srt": "srt"
        case "webvtt", "vtt": "vtt"
        case "ass": "ass"
        case "ssa": "ssa"
        case let other where !other.isEmpty: other
        default: "srt"
        }
    }

    private func fail(_ message: String) {
        logStats("Failed: \(message)", level: .error)
        phase = .failed(message)
        isBuffering = false
        // The error and its Close button live in the full player.
        exitPictureInPicture()
        userActivity()
    }

    /// Stops playback, reports the final position, and dismisses the player.
    func close() {
        guard !closed else {
            return
        }
        closed = true
        note("Closed at \(Self.logTime(position))")
        recordOfflineProgress()
        send(.stopped, stopReport())
        teardown()
        PlaybackLog.shared.endSession()
        #if os(macOS)
        // Entering picture in picture already left the automatic full screen.
        if isFullScreen, !isPictureInPicture, app.settings.openPlayerFullScreen, let window = NSApp.mainWindow {
            window.toggleFullScreen(nil)
        }
        #endif
        app.playerDidClose(after: reportChain)
    }

    /// Used at app termination: waits (up to 2 seconds) for the stop report so the resume point is saved.
    func stopForTermination() {
        guard !closed else {
            return
        }
        closed = true
        note("The app quits at \(Self.logTime(position))")
        recordOfflineProgress()
        let report = stopReport()
        teardown()
        PlaybackLog.shared.endSession()
        client.reportPlaybackStoppedBlocking(report, timeout: 2)
    }

    /// Keeps the resume point of a download locally, in case the server can't be reached.
    private func recordOfflineProgress() {
        guard offlineCopy != nil, hasReportedStart else {
            return
        }
        app.downloads.recordPlayback(item.id, position: position, duration: duration)
    }

    private func teardown() {
        tasks.forEach { $0.cancel() }
        tasks = []
        hideControlsTask?.cancel()
        bufferingIndicatorTask?.cancel()
        playPauseFlashTask?.cancel()
        pictureInPicture?.dismiss()
        pictureInPicture = nil
        engine?.stop()
        engine = nil
        audioRouteMonitor = nil
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        #if os(macOS)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        workspaceObserver = nil
        NSCursor.setHiddenUntilMouseMoves(false)
        #endif
        endActivity()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        let commands = MPRemoteCommandCenter.shared()
        [commands.togglePlayPauseCommand, commands.playCommand, commands.pauseCommand, commands.nextTrackCommand,
         commands.skipForwardCommand, commands.skipBackwardCommand, commands.changePlaybackPositionCommand]
            .forEach { $0.removeTarget(nil) }
    }

    // MARK: - Engine events

    private func handle(_ event: EngineEvent) {
        switch event {
        case let .loaded(duration):
            note("Loaded, \(duration.map(Self.logTime) ?? "unknown duration")")
            if let duration, duration > 0 {
                self.duration = duration
            }
            phase = .playing
            refreshTracks()
            selectDefaultAppSubtitle()
            if !hasReportedStart {
                hasReportedStart = true
                send(.start, progressReport())
            }
        case let .time(seconds):
            guard seconds.isFinite else {
                return
            }
            position = seconds
            if phase == .loading, seconds > 0 {
                phase = .playing
            }
            positionChanged()
        case let .duration(seconds):
            if seconds > 0 {
                duration = seconds
            }
        case let .paused(paused):
            if paused != isPaused {
                isPaused = paused
                updateActivity()
                updateNowPlaying()
                if hasReportedStart {
                    send(.progress, progressReport())
                }
                if paused {
                    userActivity()
                }
            }
        case let .buffering(buffering, progress):
            if buffering, !isBuffering {
                bufferingSince = Date()
                note("Waiting for data at \(Self.logTime(position))")
            } else if !buffering, isBuffering {
                note(String(format: "Done waiting after %.1f s", Date().timeIntervalSince(bufferingSince ?? Date())))
                bufferingSince = nil
            }
            isBuffering = buffering
            bufferProgress = progress
        case let .bufferedAhead(seconds):
            bufferedAhead = seconds
        case .tracksChanged:
            refreshTracks()
        case .ended:
            note("Reached the end")
            ended()
        case let .failed(message):
            note("\(engineKind?.rawValue ?? "The engine") failed: \(message)", level: .error)
            if !triedFallback, engineKind == .avPlayer, transcodingURL == nil, let source = mediaSource {
                if PlaybackSupport.hasMPV {
                    // AVPlayer rejected the file; mpv decodes nearly everything.
                    note("Trying mpv instead")
                    triedFallback = true
                    startAt = max(startAt, position)
                    startEngine(for: source, preferMPV: true)
                    return
                }
                if app.settings.transcodingEnabled, offlineCopy == nil {
                    note("Asking the server to transcode instead")
                    triedFallback = true
                    startAt = max(startAt, position)
                    transcodingReason = String(localized: "AVPlayer could not open the file")
                    tasks.append(Task { await startTranscoding() })
                    return
                }
            }
            fail(message)
        }
    }

    private func positionChanged() {
        if let cues = appSubtitleIndex.flatMap({ appSubtitles[$0] }) {
            subtitleText = cues.text(at: position)
        } else if subtitleText != nil {
            subtitleText = nil
        }
        updateSegment()
        updateUpNext()
    }

    private func updateSegment() {
        let skippable: Set<String> = ["Intro", "Recap", "Preview", "Commercial", "Outro"]
        let current = segments.first { segment in
            guard let type = segment.type, skippable.contains(type),
                  let start = segment.startTicks?.tickSeconds, let end = segment.endTicks?.tickSeconds
            else {
                return false
            }
            return position >= start && position < end - 1
        }
        guard let current, app.settings.segmentSkip != .off else {
            activeSegment = nil
            return
        }
        // Credits at the very end are handled by "Up Next" when there is a next item.
        if current.type == "Outro", upNext != nil {
            activeSegment = nil
            return
        }
        let key = current.id ?? "\(current.startTicks ?? 0)"
        if app.settings.segmentSkip == .automatic, !skippedSegments.contains(key) {
            skippedSegments.insert(key)
            skipActiveSegment(current)
            return
        }
        activeSegment = current
    }

    func skipActiveSegment(_ segment: MediaSegment? = nil) {
        guard let segment = segment ?? activeSegment, let end = segment.endTicks?.tickSeconds else {
            return
        }
        activeSegment = nil
        seek(to: end)
    }

    /// The next item in the queue that can play, skipping those that aren't downloaded while the server
    /// can't be reached, and what follows it.
    private var nextInQueue: (item: BaseItem, rest: [BaseItem])? {
        guard let index = queue.firstIndex(where: app.isAvailable) else {
            return nil
        }
        return (queue[index], Array(queue[(index + 1)...]))
    }

    private func updateUpNext() {
        guard app.settings.autoplayNext, !upNextDismissed, let next = nextInQueue?.item, duration > 0 else {
            upNext = nil
            return
        }
        let outroStart = segments.first { $0.type == "Outro" }?.startTicks?.tickSeconds
        let threshold = outroStart.map { min(duration - $0, 120) } ?? 0
        if remaining <= max(15, threshold) {
            upNext = next
        } else {
            upNext = nil
        }
    }

    func dismissUpNext() {
        upNextDismissed = true
        upNext = nil
    }

    private func ended() {
        guard !hasEnded else {
            return
        }
        hasEnded = true
        if app.settings.autoplayNext, !upNextDismissed, nextInQueue != nil {
            playNext()
        } else {
            position = duration
            close()
        }
    }

    // MARK: - Controls

    func togglePause() {
        guard let engine else {
            return
        }
        note(isPaused ? "Play pressed" : "Pause pressed")
        if isPaused {
            engine.play()
        } else {
            engine.pause()
        }
        flashPlayPause(paused: !isPaused)
        userActivity()
    }

    /// Shows the waiting for data only once it has lasted ``bufferingIndicatorDelay``.
    private func updateBufferingIndicator() {
        bufferingIndicatorTask?.cancel()
        guard isBuffering else {
            showsBufferingIndicator = false
            return
        }
        bufferingIndicatorTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.bufferingIndicatorDelay))
            guard !Task.isCancelled, let self, self.isBuffering else {
                return
            }
            self.showsBufferingIndicator = true
        }
    }

    /// Shows the icon of play or pause for a moment, as soon as either is pressed.
    private func flashPlayPause(paused: Bool) {
        let flash = PlayPauseFlash(isPaused: paused)
        playPauseFlash = flash
        playPauseFlashTask?.cancel()
        playPauseFlashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.playPauseFlashDuration))
            guard !Task.isCancelled, let self, self.playPauseFlash == flash else {
                return
            }
            self.playPauseFlash = nil
        }
    }

    func seek(to seconds: Double) {
        let target = min(max(0, seconds), max(0, duration - 0.5))
        note("Seek from \(Self.logTime(position)) to \(Self.logTime(target))")
        position = target
        hasEnded = false
        engine?.seek(to: target)
        positionChanged()
        send(.progress, progressReport())
    }

    func skip(by seconds: Double) {
        seek(to: position + seconds)
        userActivity()
    }

    /// Seconds the skip buttons and shortcuts jump back, from the settings.
    var skipBackSeconds: Double { app.settings.videoSkipBack }
    /// Seconds the skip buttons and shortcuts jump forward, from the settings.
    var skipForwardSeconds: Double { app.settings.videoSkipForward }

    func skipBack() {
        skip(by: -skipBackSeconds)
    }

    func skipForward() {
        skip(by: skipForwardSeconds)
    }

    func setRate(_ rate: Double) {
        note(String(format: "Speed %.2g×", rate))
        self.rate = rate
        engine?.setRate(rate)
    }

    func toggleMute() {
        note(isMuted ? "Unmuted" : "Muted")
        isMuted.toggle()
        engine?.setMuted(isMuted)
    }

    func adjustVolume(by delta: Double) {
        volume = min(100, max(0, volume + delta))
        note("Volume \(Int(volume))")
        if isMuted {
            toggleMute()
        }
    }

    func selectAudio(_ id: String) {
        note("Audio track \(id) selected")
        if transcodingURL != nil {
            if let index = Int(id) {
                switchTranscodedAudio(to: index)
            }
            return
        }
        engine?.selectAudioTrack(id)
        refreshTracks()
    }

    func selectSubtitle(_ id: String?) {
        guard let engine else {
            return
        }
        note("Subtitle track \(id ?? "off") selected")
        if engine.rendersSubtitles {
            engine.selectSubtitleTrack(id)
        } else {
            selectAppSubtitle(id.flatMap { Int($0) })
        }
        refreshTracks()
    }

    /// Opening the stats also marks the moment in the playback log, with everything they show.
    func toggleStats() {
        showStats.toggle()
        if showStats {
            refreshStats()
            logStats("Stats opened, marking this moment")
        }
    }

    func playNext() {
        guard let next = nextInQueue else {
            close()
            return
        }
        note("Moving on to “\(next.item.displayName)”")
        switchTo(next.item, queue: next.rest)
    }

    func toggleFullScreen() {
        if isPictureInPicture {
            exitPictureInPicture(enterFullScreen: true)
            return
        }
        #if os(macOS)
        NSApp.mainWindow?.toggleFullScreen(nil)
        #endif
    }

    // MARK: - Picture in picture

    var canUsePictureInPicture: Bool {
        #if os(tvOS)
        SystemPictureInPicture.isSupported
        #else
        // On touch screens, the button opens the mini player.
        true
        #endif
    }

    func togglePictureInPicture() {
        if isPictureInPicture || isMiniPlayer {
            exitPictureInPicture()
        } else {
            enterPictureInPicture()
        }
    }

    #if os(macOS)
    /// Moves the video into a floating window and hands the main window back for browsing.
    ///
    /// - Parameter automatic: Entered on switching to another app. The window keeps its full screen then,
    ///   since leaving it would pull the user back to its Space.
    func enterPictureInPicture(automatic: Bool = false) {
        guard !isPictureInPicture, !closed else {
            return
        }
        if case .failed = phase {
            return
        }
        let window = engine?.videoView.window ?? NSApp.mainWindow
        mainWindow = window
        // Undo the automatic full screen, like closing the player does.
        if !automatic, isFullScreen, app.settings.openPlayerFullScreen {
            window?.toggleFullScreen(nil)
        }
        isPictureInPicture = true
        isAutomaticPictureInPicture = automatic
        isInteractingWithControls = false
        hideControlsTask?.cancel()
        NSCursor.setHiddenUntilMouseMoves(false)
        let panel = PictureInPictureWindow(model: self, app: app, aspectRatio: videoAspectRatio, on: window?.screen)
        pictureInPicture = panel
        // Without taking focus, so the main window stays ready for browsing.
        panel.orderFrontRegardless()
    }

    /// Brings the video back into the full player.
    func exitPictureInPicture(enterFullScreen: Bool = false) {
        guard isPictureInPicture else {
            return
        }
        // Automatic picture in picture left the window's full screen as it was.
        let restoresFullScreen = enterFullScreen || (app.settings.openPlayerFullScreen && !isAutomaticPictureInPicture)
        isPictureInPicture = false
        isAutomaticPictureInPicture = false
        pictureInPicture?.dismiss()
        pictureInPicture = nil
        let window = mainWindow ?? NSApp.mainWindow
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if restoresFullScreen, let window, !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        userActivity()
    }
    #elseif os(iOS)
    /// Shrinks the video into the mini player in the lower corner, so the app is free for browsing.
    ///
    /// The system's picture in picture is left for switching to another app: the system decides where it
    /// goes and what swiping it does, so swiping it away couldn't close the video.
    func enterPictureInPicture(automatic: Bool = false) {
        guard !isPictureInPicture, !isMiniPlayer, !closed else {
            return
        }
        if case .failed = phase {
            return
        }
        isMiniPlayer = true
        isInteractingWithControls = false
        hideControlsTask?.cancel()
    }

    /// Brings the video back into the full player, or from the system's picture in picture into the app.
    func exitPictureInPicture(enterFullScreen: Bool = false) {
        if isPictureInPicture {
            pictureInPicture?.stop()
            return
        }
        guard isMiniPlayer else {
            return
        }
        isMiniPlayer = false
        userActivity()
    }
    #else
    /// Hands the video to the system's picture in picture.
    func enterPictureInPicture(automatic: Bool = false) {
        guard !isPictureInPicture, !closed else {
            return
        }
        if case .failed = phase {
            return
        }
        pictureInPicture?.start()
    }

    /// Brings the video back into the full player.
    func exitPictureInPicture(enterFullScreen: Bool = false) {
        guard isPictureInPicture else {
            return
        }
        pictureInPicture?.stop()
    }
    #endif

    #if !os(macOS)

    private func setUpPictureInPicture() {
        let pip = SystemPictureInPicture(playerLayer: sharedPlayerView.playerLayer)
        pip.setStartsAutomatically(app.settings.autoPictureInPicture)
        pip.onStart = { [weak self] automatic in
            guard let self else {
                return
            }
            isPictureInPicture = true
            isAutomaticPictureInPicture = automatic
            isInteractingWithControls = false
            hideControlsTask?.cancel()
        }
        pip.onRestore = { [weak self] in
            guard let self else {
                return
            }
            isPictureInPicture = false
            isAutomaticPictureInPicture = false
            // Back from picture in picture, the video opens in the full player, also if it was in the mini player before.
            isMiniPlayer = false
            userActivity()
        }
        pip.onDismiss = { [weak self] in
            guard let self else {
                return
            }
            // Closing the floating video ends playback, like closing the full player.
            isPictureInPicture = false
            isAutomaticPictureInPicture = false
            close()
        }
        pictureInPicture = pip
    }
    #endif

    /// Replaces the current item without dismissing the player.
    private func switchTo(_ next: BaseItem, queue: [BaseItem]) {
        recordOfflineProgress()
        send(.stopped, stopReport())
        engine?.stop()
        engine = nil
        item = next
        self.queue = queue
        startAt = next.hasResumePosition ? next.resumePosition : 0
        mediaSource = nil
        playSessionId = nil
        transcodingURL = nil
        transcodedAudioIndex = nil
        offlineCopy = nil
        position = 0
        duration = next.duration ?? 0
        chapters = []
        segments = []
        upNext = nil
        upNextDismissed = false
        activeSegment = nil
        subtitleText = nil
        appSubtitles = [:]
        appSubtitleIndex = nil
        skippedSegments = []
        hasReportedStart = false
        hasEnded = false
        triedFallback = false
        trickplayCache = [:]
        serverPlayMethod = nil
        serverTranscoding = nil
        bufferHistory = []
        beginLog()
        tasks.append(Task { await load() })
        userActivity()
    }

    // MARK: - Tracks

    private func refreshTracks() {
        guard let engine else {
            audioOptions = []
            subtitleOptions = []
            return
        }
        audioOptions = transcodingURL == nil ? engine.audioTracks : transcodedAudioOptions
        if engine.rendersSubtitles {
            subtitleOptions = engine.subtitleTracks
        } else {
            subtitleOptions = appSubtitleStreams.map { stream in
                let index = stream.index ?? -1
                var detail: [String] = []
                if let language = stream.language {
                    detail.append(Locale.current.localizedString(forLanguageCode: language) ?? language)
                }
                if stream.isExternal == true {
                    detail.append(String(localized: "External"))
                }
                return TrackOption(id: String(index), title: stream.displayTitle ?? stream.title ?? String(localized: "Subtitle \(index)"),
                                   detail: detail.joined(separator: " · "), isSelected: appSubtitleIndex == index)
            }
        }
    }

    /// Every audio track of the file, since the server can transcode any of them.
    private var transcodedAudioOptions: [TrackOption] {
        (mediaSource?.mediaStreams ?? []).filter { $0.type == "Audio" && $0.index != nil }.map { stream in
            let index = stream.index ?? -1
            let language = stream.language.map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
            return TrackOption(id: String(index), title: stream.displayTitle ?? stream.title ?? String(localized: "Audio \(index)"),
                               detail: language, isSelected: transcodedAudioIndex == index)
        }
    }

    /// Text subtitles the server can convert to WebVTT for app-side rendering.
    private var appSubtitleStreams: [MediaStream] {
        (mediaSource?.mediaStreams ?? []).filter { $0.type == "Subtitle" && $0.isTextSubtitleStream != false && $0.index != nil }
    }

    private func selectDefaultAppSubtitle() {
        guard let engine, !engine.rendersSubtitles, app.settings.subtitlesEnabled else {
            return
        }
        let streams = appSubtitleStreams
        let language = app.settings.preferredSubtitleLanguage
        let match = streams.first { !language.isEmpty && ($0.language ?? "").hasPrefix(language) }
            ?? streams.first { $0.isDefault == true || $0.isForced == true }
            ?? streams.first
        if let index = match?.index {
            selectAppSubtitle(index)
        }
    }

    private func selectAppSubtitle(_ index: Int?) {
        appSubtitleIndex = index
        subtitleText = nil
        refreshTracks()
        guard let index, appSubtitles[index] == nil, let source = mediaSource else {
            return
        }
        if let offlineCopy {
            if let file = offlineCopy.subtitleURL(streamIndex: index, format: "vtt"), let text = try? String(contentsOf: file, encoding: .utf8) {
                appSubtitles[index] = SubtitleCues(text: text)
                positionChanged()
            }
            return
        }
        let url = client.subtitleURL(itemId: item.id, mediaSourceId: source.id, streamIndex: index, format: "vtt")
        Task {
            var request = URLRequest(url: url)
            request.setValue(client.authorizationHeader, forHTTPHeaderField: "Authorization")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let text = String(data: data, encoding: .utf8)
            else {
                return
            }
            appSubtitles[index] = SubtitleCues(text: text)
            positionChanged()
        }
    }

    // MARK: - Reporting

    private enum ReportKind {
        case start
        case progress
        case stopped
    }

    /// Sends playback reports strictly in order, so "stopped" never overtakes "progress".
    private func send(_ kind: ReportKind, _ report: PlaybackReport) {
        let previous = reportChain
        let client = client
        let downloads = app.downloads
        reportChain = Task {
            await previous?.value
            switch kind {
            case .start: await client.reportPlaybackStart(report)
            case .progress: await client.reportPlaybackProgress(report)
            case .stopped:
                if await client.reportPlaybackStopped(report) {
                    downloads.markSynced(report.itemId)
                }
            }
        }
    }

    private func progressReport() -> PlaybackReport {
        PlaybackReport(
            itemId: item.id,
            mediaSourceId: mediaSource?.id,
            playSessionId: playSessionId,
            positionTicks: position.ticks,
            isPaused: isPaused,
            isMuted: isMuted,
            volumeLevel: Int(volume),
            canSeek: true,
            playMethod: transcodingURL == nil ? "DirectPlay" : "Transcode",
            audioStreamIndex: transcodingURL == nil ? nil : transcodedAudioIndex
        )
    }

    private func stopReport() -> PlaybackReport {
        var report = progressReport()
        report.isPaused = nil
        report.isMuted = nil
        report.volumeLevel = nil
        report.canSeek = nil
        if case .failed = phase {
            report.failed = true
        }
        return report
    }

    /// Saves the position every 10 seconds so resume works even after a crash.
    private func reportLoop() async {
        var tick = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else {
                return
            }
            tick += 1
            watchPlayback()
            // While paused, nothing changes worth logging.
            if tick % 10 == 0, (phase == .playing && !isPaused) || isBuffering {
                if tick % 60 == 0 {
                    logStats(stateSummary)
                } else {
                    note(stateSummary)
                }
            }
            bufferHistory.append(bufferedAhead)
            if bufferHistory.count > 120 {
                bufferHistory.removeFirst(bufferHistory.count - 120)
            }
            if phase == .playing, tick % 10 == 0, abs(position - lastReportedPosition) > 1 {
                lastReportedPosition = position
                send(.progress, progressReport())
                updateNowPlaying()
            }
            if phase == .playing, tick == 5 || tick % 30 == 0 {
                await verifyServerSession()
            }
        }
    }

    private func verifyServerSession() async {
        guard let session = try? await client.ownSession() else {
            return
        }
        serverPlayMethod = session.playState?.playMethod
        serverTranscoding = session.transcodingInfo
    }

    private func statsLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(750))
            if showStats {
                refreshStats()
            }
        }
    }

    /// What the server does with each stream, and why, e.g. "video copied · AAC · AudioCodecNotSupported".
    private static func transcodingSummary(_ info: TranscodingInfo) -> String {
        let video = info.isVideoDirect == true ? String(localized: "video copied") : (info.videoCodec ?? "?").uppercased()
        let audio = info.isAudioDirect == true ? String(localized: "audio copied") : (info.audioCodec ?? "?").uppercased()
        return ([video, audio] + (info.transcodeReasons ?? [])).joined(separator: " · ")
    }

    func refreshStats() {
        statsSections = currentStats()
    }

    private func currentStats() -> [StatSection] {
        var sections: [StatSection] = []
        var playback: [StatRow] = []
        if offlineCopy != nil {
            // Nothing is streamed, so there is no server play method to verify.
            playback.append(StatRow(label: String(localized: "Play method"), value: String(localized: "Downloaded file (offline)"), highlight: .good))
        } else if transcodingURL != nil {
            playback.append(StatRow(label: String(localized: "Play method"), value: String(localized: "Transcoding (server, HLS)")))
            if let transcoding = serverTranscoding {
                playback.append(StatRow(label: String(localized: "Server"), value: Self.transcodingSummary(transcoding)))
            } else {
                playback.append(StatRow(label: String(localized: "Server"), value: String(localized: "Verifying…")))
            }
        } else {
            playback.append(StatRow(label: String(localized: "Play method"), value: String(localized: "Direct Play (original file, static stream)"), highlight: .good))
            if let transcoding = serverTranscoding {
                let reasons = (transcoding.transcodeReasons ?? []).joined(separator: ", ")
                playback.append(StatRow(label: String(localized: "Server"), value: String(localized: "Transcoding! \(reasons)"), highlight: .warning))
            } else if let method = serverPlayMethod {
                playback.append(StatRow(label: String(localized: "Server"), value: String(localized: "\(method) · no transcoding"), highlight: .good))
            } else {
                playback.append(StatRow(label: String(localized: "Server"), value: String(localized: "Verifying…")))
            }
        }
        if let engineKind {
            playback.append(StatRow(label: String(localized: "Player"), value: "\(engineKind.rawValue) — \(engineReason)"))
        }
        playback.append(StatRow(label: String(localized: "Position"), value: "\(Format.time(position)) / \(Format.time(duration))"))
        if rate != 1 {
            playback.append(StatRow(label: String(localized: "Speed"), value: String(format: "%.2g×", rate)))
        }
        sections.append(StatSection(title: String(localized: "Playback"), rows: playback))

        if let source = mediaSource {
            var file: [StatRow] = []
            if let path = source.path {
                file.append(StatRow(label: String(localized: "File"), value: (path as NSString).lastPathComponent))
            }
            if let container = source.container {
                file.append(StatRow(label: String(localized: "Container"), value: container.uppercased()))
            }
            if let size = source.size {
                file.append(StatRow(label: String(localized: "Size"), value: Format.bytes(Double(size))))
            }
            if let bitrate = source.bitrate {
                file.append(StatRow(label: String(localized: "Bitrate"), value: Format.bitrate(Double(bitrate))))
            }
            let streams = source.mediaStreams ?? []
            if let video = streams.first(where: { $0.type == "Video" }) {
                file.append(StatRow(label: String(localized: "Video"), value: MediaDescription.video(video)))
            }
            if let audio = streams.first(where: { $0.type == "Audio" && $0.isDefault == true }) ?? streams.first(where: { $0.type == "Audio" }) {
                file.append(StatRow(label: String(localized: "Audio"), value: MediaDescription.audio(audio)))
            }
            let subtitleCount = streams.filter { $0.type == "Subtitle" }.count
            if subtitleCount > 0 {
                file.append(StatRow(label: String(localized: "Subtitles"), value: String(localized: "\(subtitleCount) tracks")))
            }
            sections.append(StatSection(title: String(localized: "Source"), rows: file))
        }
        sections += engine?.collectStats() ?? []
        return sections.filter { !$0.rows.isEmpty }
    }

    // MARK: - Playback log

    private func note(_ message: String, level: PlaybackLog.Level = .info) {
        PlaybackLog.shared.log("Player", message, level: level)
    }

    /// Starts the log of the current item with what it takes to make sense of it later: the app, the device,
    /// the server, the item, and the settings.
    private func beginLog() {
        PlaybackLog.shared.beginSession(title: item.seriesName.map { "\($0) – \(item.displayName)" } ?? item.displayName)
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        note("JellyJelly \(version) on \(Self.hardwareModel), \(ProcessInfo.processInfo.operatingSystemVersionString); "
            + "server \(app.serverName ?? "?"), Jellyfin \(app.serverVersion ?? "?")")
        note("Playing “\(item.displayName)”, \(item.type ?? "item") \(item.id)" + (item.seriesName.map { " of “\($0)”" } ?? "")
            + (startAt > 0 ? ", resuming at \(Self.logTime(startAt))" : ""))
        let settings = app.settings
        var options = ["buffer ahead \(settings.bufferAheadSeconds) s", "pre-buffer \(settings.prebufferSeconds) s"]
        #if os(macOS)
        options += ["engine \(settings.enginePreference.rawValue)", "mpv cache \(settings.cacheSizeMB) MB",
                    "hardware decoding \(settings.hardwareDecoding ? "on" : "off")", "mpv \(PlaybackSupport.hasMPV ? "installed" : "missing")"]
        #endif
        options += ["transcoding \(settings.transcodingEnabled ? "allowed" : "off")", "volume \(Int(volume))",
                    "audio language \(settings.preferredAudioLanguage.isEmpty ? "default" : settings.preferredAudioLanguage)"]
        note("Settings: " + options.joined(separator: ", "))
    }

    /// What the server knows about the file, to compare with what the engine makes of it.
    private func logSource(_ source: MediaSource) {
        var file = [source.path.map { ($0 as NSString).lastPathComponent } ?? "no path", (source.container ?? "?").uppercased()]
        if let size = source.size {
            file.append(Format.bytes(Double(size)))
        }
        if let bitrate = source.bitrate {
            file.append(Format.bitrate(Double(bitrate)))
        }
        var lines = ["File: " + file.joined(separator: ", ")]
        for stream in source.mediaStreams ?? [] {
            let bitrate = stream.bitRate.map { ", " + Format.bitrate(Double($0)) } ?? ""
            switch stream.type {
            case "Video":
                lines.append("Video stream \(stream.index ?? -1): \(MediaDescription.video(stream))\(bitrate)")
            case "Audio":
                lines.append("Audio stream \(stream.index ?? -1): \(stream.codec ?? "?"), \(MediaDescription.audio(stream))\(bitrate)"
                    + (stream.isDefault == true ? ", default" : ""))
            default:
                break
            }
        }
        let subtitles = (source.mediaStreams ?? []).filter { $0.type == "Subtitle" }.count
        if subtitles > 0 {
            lines.append("\(subtitles) subtitle streams")
        }
        note(lines.joined(separator: "\n"))
    }

    /// Logs the stats overlay's numbers, whether it's open or not.
    private func logStats(_ heading: String, level: PlaybackLog.Level = .info) {
        let lines = currentStats().map { section in
            "\(section.title): " + section.rows.map { "\($0.label) \($0.value)" }.joined(separator: " · ")
        }
        note(([heading] + lines).joined(separator: "\n"), level: level)
    }

    private var stateSummary: String {
        var state = isBuffering ? "waiting for data" : isPaused ? "paused" : "playing"
        if rate != 1 {
            state += String(format: " at %.2g×", rate)
        }
        if isMuted {
            state += ", muted"
        }
        return "At \(Self.logTime(position)) of \(Self.logTime(duration)), \(state), " + String(format: "%.1f s buffered ahead", bufferedAhead)
    }

    /// Notices, every second, a video that plays without its position moving, or that waits for data for long,
    /// and logs everything the stats know then.
    private func watchPlayback() {
        if phase == .playing, !isPaused, !isBuffering, abs(position - watchedPosition) < 0.05 {
            stuckSeconds += 1
            if stuckSeconds == 3 {
                logStats("The position hasn't moved for 3 s, though nothing is paused or waiting", level: .warning)
            }
        } else {
            if stuckSeconds >= 3 {
                note("The position moves again after \(stuckSeconds) s")
            }
            stuckSeconds = 0
        }
        watchedPosition = position
        waitingSeconds = isBuffering ? waitingSeconds + 1 : 0
        if [10, 30, 60, 120, 300].contains(waitingSeconds) {
            logStats("Still waiting for data after \(waitingSeconds) s", level: .warning)
        }
    }

    /// A time with tenths of seconds, like 1:02:03.4.
    private static func logTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else {
            return Format.time(seconds)
        }
        return Format.time(seconds) + ".\(Int(seconds * 10) % 10)"
    }

    private static var hardwareModel: String {
        #if os(macOS)
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
        #else
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"].map { "\($0) Simulator" } ?? machine
        #endif
    }

    // MARK: - Trickplay

    var trickplayInfo: (width: Int, info: TrickplayInfo)? {
        guard let sourceId = mediaSource?.id, let byWidth = item.trickplay?[sourceId] ?? item.trickplay?.values.first else {
            return nil
        }
        let candidates = byWidth.compactMap { key, value in Int(key).map { ($0, value) } }.sorted { $0.0 < $1.0 }
        guard let best = candidates.first(where: { $0.0 >= 320 }) ?? candidates.last else {
            return nil
        }
        return (best.0, best.1)
    }

    /// The preview thumbnail for a position, cut from the server's trickplay tile sheet.
    func trickplayThumbnail(at seconds: Double) async -> CGImage? {
        guard let (width, info) = trickplayInfo, let sourceId = mediaSource?.id,
              let interval = info.interval, interval > 0,
              let columns = info.tileWidth, let rows = info.tileHeight, columns > 0, rows > 0
        else {
            return nil
        }
        let index = Int(seconds * 1000) / interval
        let perSheet = columns * rows
        let sheetIndex = index / perSheet
        let sheet: CGImage
        if let cached = trickplayCache[sheetIndex] {
            sheet = cached
        } else {
            let url = client.trickplayTileURL(itemId: item.id, mediaSourceId: sourceId, width: width, index: sheetIndex)
            guard let image = await ImageLoader.shared.image(for: url) else {
                return nil
            }
            trickplayCache[sheetIndex] = image
            sheet = image
        }
        let tile = index % perSheet
        let thumbWidth = sheet.width / columns
        let thumbHeight = info.height.map { min($0, sheet.height / rows) } ?? sheet.height / rows
        let rect = CGRect(x: (tile % columns) * thumbWidth, y: (tile / columns) * thumbHeight, width: thumbWidth, height: thumbHeight)
        return sheet.cropping(to: rect)
    }

    // MARK: - Controls visibility

    /// Hides the controls right away, e.g. on tapping the video while they show.
    func hideControls() {
        hideControlsTask?.cancel()
        if !isPaused, phase == .playing {
            controlsVisible = false
        }
    }

    func userActivity() {
        controlsVisible = true
        hideControlsTask?.cancel()
        hideControlsTask = Task { [weak self] in
            // The remote is slower to reach for than the mouse.
            try? await Task.sleep(for: .seconds(Metrics.isTV ? 5 : 3))
            guard !Task.isCancelled, let self else {
                return
            }
            if !self.isPaused, self.phase == .playing, !self.isInteractingWithControls {
                self.controlsVisible = false
                #if os(macOS)
                // While browsing next to the floating window, the cursor must stay visible.
                if !self.isPictureInPicture {
                    NSCursor.setHiddenUntilMouseMoves(true)
                }
                #endif
            }
        }
    }

    // MARK: - Keyboard

    /// A key press the player reacts to, independent of how the platform reports it.
    enum Key {
        case space
        case left
        case right
        case up
        case down
        case escape
        case returnKey
        case character(String)
    }

    #if os(macOS)
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let key = KeyPress(code: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags, window: event.window)
            let handled = MainActor.assumeIsolated {
                self?.handleKey(key) ?? false
            }
            return handled ? nil : event
        }
    }

    private struct KeyPress {
        var code: UInt16
        var characters: String?
        var modifiers: NSEvent.ModifierFlags
        var window: NSWindow?
    }

    private func handleKey(_ key: KeyPress) -> Bool {
        // Leave shortcuts with Command to the menu bar and text input to text fields.
        if key.modifiers.contains(.command) || NSApp.keyWindow?.firstResponder is NSTextView {
            return false
        }
        if isPictureInPicture {
            // Keys typed while browsing belong to the main window, not to playback.
            guard let window = key.window, window === pictureInPicture else {
                return false
            }
            if key.code == 53 {
                exitPictureInPicture()
                return true
            }
        }
        let mapped: Key? = switch key.code {
        case 49: .space
        case 123: .left
        case 124: .right
        case 126: .up
        case 125: .down
        case 53: .escape
        case 36: .returnKey
        default: key.characters.map { .character($0) }
        }
        guard let mapped else {
            return false
        }
        return handleKey(mapped, shift: key.modifiers.contains(.shift))
    }
    #endif

    /// Runs the player's keyboard shortcut for `key`.
    ///
    /// - Returns: Whether the key was a shortcut.
    func handleKey(_ key: Key, shift: Bool) -> Bool {
        switch key {
        case .space: togglePause()
        case .left: shift ? skip(by: -60) : skipBack()
        case .right: shift ? skip(by: 60) : skipForward()
        case .up: adjustVolume(by: 5)
        case .down: adjustVolume(by: -5)
        case .escape:
            if isFullScreen {
                toggleFullScreen()
            } else {
                close()
            }
        case .returnKey:
            if activeSegment != nil {
                skipActiveSegment()
            } else if upNext != nil {
                playNext()
            } else {
                return false
            }
        case let .character(characters):
            switch characters.lowercased() {
            case "k": togglePause()
            case "j": skipBack()
            case "l": skipForward()
            case "f": toggleFullScreen()
            case "p": togglePictureInPicture()
            case "m": toggleMute()
            case "i": toggleStats()
            case "n": playNext()
            case "s":
                if activeSegment != nil {
                    skipActiveSegment()
                }
            case "c": cycleSubtitles()
            case "[": setRate(max(0.25, rate - 0.25))
            case "]": setRate(min(3, rate + 0.25))
            case "=": setRate(1)
            default: return false
            }
        }
        userActivity()
        return true
    }

    private func cycleSubtitles() {
        let options = subtitleOptions
        guard !options.isEmpty else {
            return
        }
        if let current = options.firstIndex(where: \.isSelected) {
            selectSubtitle(current + 1 < options.count ? options[current + 1].id : nil)
        } else {
            selectSubtitle(options[0].id)
        }
    }

    // MARK: - System integration

    #if os(macOS)
    private func observeWindow() {
        let center = NotificationCenter.default
        isFullScreen = NSApp.mainWindow?.styleMask.contains(.fullScreen) ?? false
        windowObservers = [
            center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isFullScreen = true }
            },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isFullScreen = false }
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applicationDidBecomeActive() }
            },
        ]
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.otherApplicationDidActivate(application) }
        }
    }

    /// Keeps a playing video in view while another app is in front.
    ///
    /// Menu bar apps and other agents activate on interaction without covering the window,
    /// so only regular apps trigger picture in picture.
    private func otherApplicationDidActivate(_ application: NSRunningApplication?) {
        guard let application, application != .current, application.activationPolicy == .regular,
              app.settings.autoPictureInPicture, !isPictureInPicture, !isPaused, phase == .playing,
              engine?.videoView.window?.isVisible == true
        else {
            return
        }
        enterPictureInPicture(automatic: true)
    }

    /// Returns to the full player, unless picture in picture was entered by hand.
    private func applicationDidBecomeActive() {
        guard isAutomaticPictureInPicture else {
            return
        }
        exitPictureInPicture()
    }
    #else
    private func observeWindow() {
        let center = NotificationCenter.default
        windowObservers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applicationDidEnterBackground() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applicationDidBecomeActive() }
            },
        ]
    }

    /// Saves the resume point, since iOS may end the app while it's in the background.
    private func applicationDidEnterBackground() {
        note("The app moved to the background" + (isPictureInPicture ? ", picture in picture" : ""))
        guard hasReportedStart, !closed else {
            return
        }
        recordOfflineProgress()
        send(.progress, progressReport())
    }

    /// Returns to the full player, unless picture in picture was entered by hand.
    private func applicationDidBecomeActive() {
        note("The app is active again")
        guard isAutomaticPictureInPicture else {
            return
        }
        exitPictureInPicture()
    }
    #endif

    private func updateActivity() {
        if isPaused {
            endActivity()
        } else if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing video")
            #if os(iOS) || os(tvOS)
            UIApplication.shared.isIdleTimerDisabled = true
            #endif
        }
    }

    private func endActivity() {
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
        activity = nil
        #if os(iOS) || os(tvOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    private func configureRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePause() }
            return .success
        }
        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine?.play() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine?.pause() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNext() }
            return .success
        }
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: skipForwardSeconds)]
        commands.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipForward() }
            return .success
        }
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: skipBackSeconds)]
        commands.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipBack() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.displayName,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0 : rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let series = item.seriesName {
            info[MPMediaItemPropertyArtist] = series
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPaused ? .paused : .playing
    }
}

/// Human-readable summaries of Jellyfin stream metadata.
enum MediaDescription {
    static func codecName(_ codec: String?) -> String {
        switch (codec ?? "").lowercased() {
        case "h264", "avc": "H.264"
        case "hevc", "h265": "HEVC"
        case "av1": "AV1"
        case "vp9": "VP9"
        case "vp8": "VP8"
        case "mpeg2video": "MPEG-2"
        case "aac": "AAC"
        case "ac3": "Dolby Digital"
        case "eac3": "Dolby Digital+"
        case "truehd": "TrueHD"
        case "dts": "DTS"
        case "opus": "Opus"
        case "vorbis": "Vorbis"
        case "flac": "FLAC"
        case "mp3": "MP3"
        case "": String(localized: "Unknown")
        case let other: other.uppercased()
        }
    }

    static func resolutionLabel(_ stream: MediaStream?) -> String? {
        guard let width = stream?.width, let height = stream?.height else {
            return nil
        }
        switch max(width, height * 16 / 9) {
        case 3800...: return "4K"
        case 2500...: return "1440p"
        case 1900...: return "1080p"
        case 1260...: return "720p"
        default: return "\(height)p"
        }
    }

    static func rangeLabel(_ stream: MediaStream?) -> String? {
        guard let type = stream?.videoRangeType, type != "SDR", type != "Unknown" else {
            return nil
        }
        if type.hasPrefix("DOVI") {
            return "Dolby Vision"
        }
        switch type {
        case "HDR10Plus": return "HDR10+"
        default: return type
        }
    }

    static func video(_ stream: MediaStream) -> String {
        var parts = [codecName(stream.codec)]
        if let profile = stream.profile {
            parts[0] += " \(profile)"
        }
        if let width = stream.width, let height = stream.height {
            parts.append("\(width)×\(height)")
        }
        if let fps = stream.realFrameRate ?? stream.averageFrameRate {
            parts.append(String(format: "%.3g fps", fps))
        }
        if let depth = stream.bitDepth {
            parts.append("\(depth)-bit")
        }
        parts.append(rangeLabel(stream) ?? "SDR")
        return parts.joined(separator: " · ")
    }

    static func audio(_ stream: MediaStream) -> String {
        var parts = [codecName(stream.codec)]
        if let layout = stream.channelLayout {
            parts.append(layout)
        } else if let channels = stream.channels {
            parts.append(channelDescription(channels))
        }
        if let language = stream.language {
            parts.append(Locale.current.localizedString(forLanguageCode: language) ?? language)
        }
        return parts.joined(separator: " · ")
    }
}
