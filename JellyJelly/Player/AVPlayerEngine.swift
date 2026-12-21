#if os(macOS)
import AppKit
#else
import UIKit
#endif
import AVFoundation
import VideoToolbox

/// Apple's player, used for MP4/MOV files with codecs the system decodes natively, and for the server's HLS streams.
@MainActor
final class AVPlayerEngine: PlaybackEngine {
    let kind = EngineKind.avPlayer
    var onEvent: ((EngineEvent) -> Void)?
    var videoView: PlatformView { view }
    /// The layer showing the video, which system picture in picture takes over on iOS.
    var playerLayer: AVPlayerLayer { view.playerLayer }
    let rendersSubtitles = false

    private let player: AVPlayer
    private let view: PlayerLayerView
    private var item: AVPlayerItem?
    /// Streams go through a disk cache; downloaded files play straight from disk.
    private var cache: StreamCache?
    /// The video track, for looking up where the file stores a point in time.
    private var sampleTrack: AVAssetTrack?
    private var readAheadSeconds: Double = 0
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var notificationTokens: [NSObjectProtocol] = []
    private var startAt: Double = 0
    private var didLoad = false
    private var stallCount = 0
    private var rate: Float = 1
    private var audioGroup: AVMediaSelectionGroup?
    private var lastBufferingState: Bool?
    private var lastTimeControlStatus: AVPlayer.TimeControlStatus?
    private var lastTracks = ""
    private var hadAudio = false
    private var trackInfo: [TrackInfo] = []
    private var lastBufferedAhead: Double = 0
    private var seeking = false
    /// From loading until playback starts at the resume point. AVPlayer reports itself paused all this time,
    /// which would show a play button instead of the loading indicator, so its state doesn't count yet.
    private var isStarting = true
    /// Pausing while it starts keeps the video paused once it's ready.
    private var startsPaused = false

    private struct TrackInfo {
        var trackID: CMPersistentTrackID
        var isVideo: Bool
        var codec: String
        var frameRate: Float
        var dataRate: Float
        var channels: Int?
        var sampleRate: Double?
    }

    static let nativeContainers: Set<String> = ["mp4", "m4v", "mov"]
    static let nativeVideoCodecs: Set<String> = ["h264", "avc", "avc1", "hevc", "h265", "hvc1", "hev1", "mpeg4", "prores"]
    static let nativeAudioCodecs: Set<String> = ["aac", "ac3", "eac3", "mp3", "alac", "flac", "opus"]
    /// Codecs AVFoundation only decodes on Macs with a hardware decoder for them, like AV1 from M3 on.
    static let hardwareVideoCodecs: [String: CMVideoCodecType] = [
        "vp9": kCMVideoCodecType_VP9, "vp09": kCMVideoCodecType_VP9,
        "av1": kCMVideoCodecType_AV1, "av01": kCMVideoCodecType_AV1,
    ]

    /// macOS and iOS ship a hardware VP9 decoder but only offer it to AVFoundation on request.
    /// Without it, VP9 videos stay black while their audio plays.
    private static let registerSupplementalDecoders: Void = VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)

    /// Whether AVFoundation can open this file directly, without help from the server.
    /// It needs fewer resources than mpv, so it plays everything it supports.
    static func canPlay(_ source: MediaSource) -> Bool {
        let containers = (source.container ?? "").lowercased().split(separator: ",").map(String.init)
        guard containers.contains(where: nativeContainers.contains) else {
            return false
        }
        let streams = source.mediaStreams ?? []
        guard let video = streams.first(where: { $0.type == "Video" }),
              canDecode(video: (video.codec ?? "").lowercased())
        else {
            return false
        }
        // AVPlayer silently drops audio tracks it can't decode, so those need mpv.
        return streams.filter { $0.type == "Audio" }.allSatisfy { stream in
            let codec = (stream.codec ?? "").lowercased()
            return nativeAudioCodecs.contains(codec) || codec.hasPrefix("pcm_")
        }
    }

    private static func canDecode(video codec: String) -> Bool {
        if nativeVideoCodecs.contains(codec) {
            return true
        }
        guard let type = hardwareVideoCodecs[codec] else {
            return false
        }
        registerSupplementalDecoders
        return VTIsHardwareDecodeSupported(type)
    }

    /// - Parameters:
    ///   - player: The player to drive. iOS keeps one for every item, so picture in picture survives moving to the next video.
    ///   - view: The view showing `player`.
    init(player: AVPlayer? = nil, view: PlayerLayerView? = nil) {
        let player = player ?? AVPlayer()
        let view = view ?? PlayerLayerView()
        self.player = player
        self.view = view
        Self.registerSupplementalDecoders
        view.playerLayer.player = player
        player.automaticallyWaitsToMinimizeStalling = true
        player.preventsDisplaySleepDuringVideoPlayback = true
        player.appliesMediaSelectionCriteriaAutomatically = true
    }

    func load(_ source: PlaybackSource) {
        onEvent?(.paused(false))
        onEvent?(.buffering(true, progress: nil))
        readAheadSeconds = Double(max(30, source.bufferAheadSeconds))
        startAt = source.startAt
        player.volume = Float(source.volume / 100)
        if !source.preferredAudioLanguage.isEmpty {
            let criteria = AVPlayerMediaSelectionCriteria(preferredLanguages: [source.preferredAudioLanguage], preferredMediaCharacteristics: nil)
            player.setMediaSelectionCriteria(criteria, forMediaCharacteristic: .audible)
        }
        // The stream cache downloads single files; AVPlayer loads HLS segments itself.
        guard !source.url.isFileURL, !source.isTranscoded else {
            note("Opening \(source.isTranscoded ? "the server's HLS stream" : "the downloaded file") \(source.url.isFileURL ? source.url.lastPathComponent : source.url.absoluteString)")
            open(source.url, source: source)
            return
        }
        note("Opening \(source.url.absoluteString) through the stream cache")
        let cache = StreamCache(url: source.url, headers: source.headers, readAheadSeconds: source.bufferAheadSeconds)
        self.cache = cache
        Task { [weak self] in
            let url = await cache.start()
            guard let self, self.cache === cache else {
                return
            }
            if url == nil {
                // Without its server, the cache can't feed AVPlayer, which then streams from the server itself.
                note("The stream cache couldn't start, so AVPlayer streams from the server itself", level: .warning)
                cache.close()
                self.cache = nil
            }
            open(url ?? source.url, source: source)
        }
    }

    private func open(_ url: URL, source: PlaybackSource) {
        let asset = AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": source.headers,
            AVURLAssetPreferPreciseDurationAndTimingKey: false,
        ])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = TimeInterval(source.bufferAheadSeconds)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        self.item = item
        observe(item)
        player.replaceCurrentItem(with: item)

        Task { [weak self] in
            if let group = try? await asset.loadMediaSelectionGroup(for: .audible) {
                self?.audioGroup = group
                self?.onEvent?(.tracksChanged)
            }
            await self?.loadTrackInfo(asset)
        }
    }

    private func observe(_ item: AVPlayerItem) {
        observations = [
            item.observe(\.status, options: [.new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    self?.statusChanged(item)
                }
            },
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
                DispatchQueue.main.async {
                    self?.timeControlChanged()
                }
            },
            item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.reportBufferedAhead()
                }
            },
            item.observe(\.duration, options: [.new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    let seconds = item.duration.seconds
                    if seconds.isFinite, seconds > 0 {
                        self?.onEvent?(.duration(seconds))
                    }
                }
            },
            // A video whose audio track turns off plays on without sound.
            item.observe(\.tracks, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.tracksChanged()
                }
            },
        ]
        let center = NotificationCenter.default
        notificationTokens = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onEvent?(.ended)
                }
            },
            center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else {
                        return
                    }
                    self.stallCount += 1
                    self.note("Stalled: \(self.bufferSnapshot)", level: .warning)
                }
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated {
                    self?.note("Failed to play to the end: \(PlaybackLog.describe(error)); \(self?.bufferSnapshot ?? "")", level: .error)
                    self?.onEvent?(.failed(error?.localizedDescription ?? String(localized: "Playback failed.")))
                }
            },
            center.addObserver(forName: .AVPlayerItemNewErrorLogEntry, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.logLastError()
                }
            },
            center.addObserver(forName: .AVPlayerItemNewAccessLogEntry, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.logLastAccess()
                }
            },
        ]
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.didLoad else {
                    return
                }
                self.onEvent?(.time(time.seconds))
                // While seeking, the time is still that of the old position.
                if let cache = self.cache, !self.seeking, let duration = self.item?.duration.seconds {
                    cache.updatePlayhead(time.seconds, duration: duration,
                                         byteOffset: self.byteOffset(at: time.seconds),
                                         readAheadByteOffset: self.byteOffset(at: min(duration, time.seconds + self.readAheadSeconds)))
                    self.reportBufferedAhead()
                }
            }
        }
    }

    private func statusChanged(_ item: AVPlayerItem) {
        switch item.status {
        case .readyToPlay where !didLoad:
            didLoad = true
            let duration = item.duration.seconds
            note(String(format: "Ready to play, %.1f s long", duration) + (startAt > 0 ? String(format: ", starting at %.1f s", startAt) : ""))
            onEvent?(.loaded(duration: duration.isFinite ? duration : nil))
            if startAt > 0 {
                seeking = true
                cache?.seek()
                player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.seeking = false
                        self?.finishStarting()
                    }
                }
            } else {
                finishStarting()
            }
        case .failed:
            note("The item failed: \(PlaybackLog.describe(item.error)); player: \(PlaybackLog.describe(player.error))", level: .error)
            onEvent?(.failed(item.error?.localizedDescription ?? String(localized: "AVPlayer could not open this file.")))
        default:
            break
        }
    }

    /// Plays from the resume point, unless paused while starting, and from then on reports AVPlayer's state.
    private func finishStarting() {
        isStarting = false
        if !startsPaused {
            player.playImmediately(atRate: rate)
        }
        timeControlChanged()
    }

    private func timeControlChanged() {
        guard !isStarting else {
            return
        }
        let status = player.timeControlStatus
        if status != lastTimeControlStatus {
            lastTimeControlStatus = status
            switch status {
            case .paused:
                note("Paused")
            case .playing:
                note(String(format: "Playing at %.2g×", player.rate))
            case .waitingToPlayAtSpecifiedRate:
                let reason = player.reasonForWaitingToPlay?.rawValue ?? "unknown"
                note("Waiting (\(reason))\(seeking ? " for a seek" : ""): \(bufferSnapshot)", level: seeking ? .info : .warning)
            @unknown default:
                note("Unknown state \(status.rawValue)")
            }
        }
        let waiting = status == .waitingToPlayAtSpecifiedRate
            && player.reasonForWaitingToPlay != .noItemToPlay
        if waiting != lastBufferingState {
            lastBufferingState = waiting
            onEvent?(.buffering(waiting, progress: nil))
        }
        onEvent?(.paused(player.timeControlStatus == .paused))
    }

    private var bufferedAhead: Double {
        guard let item else {
            return 0
        }
        let now = item.currentTime().seconds
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = (range.start + range.duration).seconds
            if now >= start - 0.5, now <= end {
                return max(0, end - now)
            }
        }
        return 0
    }

    private func reportBufferedAhead() {
        let ahead = bufferedAhead
        // While it renders video, AVPlayer now and then drops a block just ahead of the playhead.
        // The stream cache has it on disk, so this only stalls playback without one.
        if lastBufferedAhead >= 30, ahead < 5, !seeking {
            note(String(format: "Player buffer collapsed from %.1f s: ", lastBufferedAhead) + bufferSnapshot)
        }
        lastBufferedAhead = ahead
        onEvent?(.bufferedAhead(max(ahead, cache?.statistics.cachedAheadSeconds ?? 0)))
    }

    /// The playhead, every loaded range, AVPlayer's own buffer verdicts, and the stream cache.
    private var bufferSnapshot: String {
        guard let item else {
            return "no item"
        }
        let ranges = item.loadedTimeRanges.map { value in
            let range = value.timeRangeValue
            return String(format: "%.1f–%.1f", range.start.seconds, (range.start + range.duration).seconds)
        }
        var snapshot = String(format: "position %.1f, ", item.currentTime().seconds)
            + "ranges [\(ranges.joined(separator: ", "))], "
            + "likely to keep up \(item.isPlaybackLikelyToKeepUp), buffer empty \(item.isPlaybackBufferEmpty)"
        if let ahead = cache?.statistics.cachedAheadSeconds {
            snapshot += String(format: ", cached ahead %.1f s", ahead)
        }
        return snapshot
    }

    // MARK: - Log

    private func note(_ message: String, level: PlaybackLog.Level = .info) {
        PlaybackLog.shared.log("AVPlayer", message, level: level)
    }

    /// Logs the item's tracks whenever they change, like an audio track that turns off.
    private func tracksChanged() {
        guard let item else {
            return
        }
        let tracks = item.tracks.map { track in
            let assetTrack = track.assetTrack
            var text = assetTrack?.mediaType.rawValue ?? "?"
            if let codec = trackInfo.first(where: { $0.trackID == assetTrack?.trackID })?.codec {
                text += " " + codec
            }
            return text + (track.isEnabled ? " on" : " off")
        }
        .joined(separator: ", ")
        guard tracks != lastTracks else {
            return
        }
        lastTracks = tracks
        let hasAudio = item.tracks.contains { $0.isEnabled && $0.assetTrack?.mediaType == .audio }
        note("Tracks: \(tracks.isEmpty ? "none" : tracks)", level: hadAudio && !hasAudio ? .warning : .info)
        hadAudio = hasAudio
    }

    /// AVPlayer's own record of a network or decoding error, which it often recovers from without failing.
    private func logLastError() {
        guard let event = item?.errorLog()?.events.last else {
            return
        }
        var text = "AVPlayer error \(event.errorDomain) \(event.errorStatusCode)"
        if let comment = event.errorComment {
            text += ": \(comment)"
        }
        if let uri = event.uri {
            text += " (\(uri))"
        }
        note(text + "; " + bufferSnapshot, level: .warning)
    }

    /// AVPlayer's summary of what it loaded, written when it starts loading anew, such as after a stall or a seek.
    private func logLastAccess() {
        guard let event = item?.accessLog()?.events.last else {
            return
        }
        var parts: [String] = []
        if event.indicatedBitrate > 0 {
            parts.append("indicated " + Format.bitrate(event.indicatedBitrate))
        }
        if event.observedBitrate > 0 {
            parts.append("observed " + Format.bitrate(event.observedBitrate))
        }
        parts.append("\(event.numberOfStalls) stalls")
        parts.append("\(Format.bytes(Double(max(0, event.numberOfBytesTransferred)))) transferred")
        if event.numberOfDroppedVideoFrames > 0 {
            parts.append("\(event.numberOfDroppedVideoFrames) dropped frames")
        }
        if let server = event.serverAddress {
            parts.append("from \(server)")
        }
        note("Access log: " + parts.joined(separator: ", "))
    }

    // MARK: - Controls

    func play() {
        guard !isStarting else {
            // Playing before the item is ready would start it at the beginning rather than at the resume point.
            startsPaused = false
            onEvent?(.paused(false))
            return
        }
        player.playImmediately(atRate: rate)
    }

    func pause() {
        guard !isStarting else {
            startsPaused = true
            onEvent?(.paused(true))
            return
        }
        player.pause()
    }

    func seek(to seconds: Double) {
        seeking = true
        cache?.seek()
        onEvent?(.buffering(true, progress: nil))
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                if !finished {
                    self?.note(String(format: "The seek to %.1f s was interrupted", seconds))
                }
                self?.seeking = false
                self?.lastBufferingState = nil
                self?.timeControlChanged()
            }
        }
    }

    func setRate(_ rate: Double) {
        self.rate = Float(rate)
        if player.timeControlStatus != .paused {
            player.rate = Float(rate)
        }
    }

    func setVolume(_ volume: Double) {
        player.volume = Float(volume / 100)
    }

    func setMuted(_ muted: Bool) {
        player.isMuted = muted
    }

    func setSubtitleScale(_ scale: Double) {}

    var audioTracks: [TrackOption] {
        guard let item, let group = audioGroup else {
            return []
        }
        let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        return group.options.enumerated().map { index, option in
            let language = option.locale.flatMap { Locale.current.localizedString(forLanguageCode: $0.identifier) }
            return TrackOption(id: String(index), title: option.displayName, detail: language, isSelected: option == selected)
        }
    }

    var subtitleTracks: [TrackOption] { [] }

    func selectAudioTrack(_ id: String) {
        guard let item, let group = audioGroup, let index = Int(id), group.options.indices.contains(index) else {
            return
        }
        item.select(group.options[index], in: group)
        note("Selected the audio track \(group.options[index].displayName)")
        onEvent?(.tracksChanged)
    }

    func selectSubtitleTrack(_ id: String?) {}

    func stop() {
        note("Stopped")
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        observations.forEach { $0.invalidate() }
        observations = []
        notificationTokens.forEach(NotificationCenter.default.removeObserver)
        notificationTokens = []
        player.pause()
        player.replaceCurrentItem(with: nil)
        item = nil
        cache?.close()
        cache = nil
    }

    // MARK: - Stats

    func collectStats() -> [StatSection] {
        guard let item else {
            return []
        }
        var video: [StatRow] = []
        var audio: [StatRow] = []
        let enabledAudio = Set(item.tracks.filter { $0.isEnabled && $0.assetTrack?.mediaType == .audio }.compactMap { $0.assetTrack?.trackID })
        for track in trackInfo {
            if track.isVideo {
                video.append(StatRow(label: String(localized: "Codec"), value: track.codec))
                let size = item.presentationSize
                video.append(StatRow(label: String(localized: "Resolution"), value: "\(Int(size.width))×\(Int(size.height))"))
                video.append(StatRow(label: String(localized: "Frame rate"), value: String(format: "%.3f fps", track.frameRate)))
                if track.dataRate > 0 {
                    video.append(StatRow(label: String(localized: "Bitrate"), value: Format.bitrate(Double(track.dataRate))))
                }
                video.append(StatRow(label: String(localized: "Decoder"), value: String(localized: "VideoToolbox (hardware)"), highlight: .good))
            } else if enabledAudio.contains(track.trackID) {
                audio.append(StatRow(label: String(localized: "Codec"), value: track.codec))
                if let channels = track.channels, let sampleRate = track.sampleRate {
                    audio.append(StatRow(label: String(localized: "Channels"), value: "\(channelDescription(channels)) · \(Int(sampleRate)) Hz"))
                }
                if track.dataRate > 0 {
                    audio.append(StatRow(label: String(localized: "Bitrate"), value: Format.bitrate(Double(track.dataRate))))
                }
            }
        }
        if !trackInfo.contains(where: \.isVideo), item.presentationSize.width > 0 {
            // HLS streams don't expose their tracks, but the item knows the size of the decoded video.
            let size = item.presentationSize
            video.append(StatRow(label: String(localized: "Resolution"), value: "\(Int(size.width))×\(Int(size.height))"))
        }
        if let event = item.accessLog()?.events.last, event.numberOfDroppedVideoFrames >= 0 {
            video.append(StatRow(label: String(localized: "Dropped frames"), value: "\(event.numberOfDroppedVideoFrames)",
                                 highlight: event.numberOfDroppedVideoFrames > 0 ? .warning : .good))
        }

        var buffer: [StatRow] = []
        let playerAhead = bufferedAhead
        let cacheStatistics = cache?.statistics
        let ahead = max(playerAhead, cacheStatistics?.cachedAheadSeconds ?? 0)
        buffer.append(StatRow(label: String(localized: "Buffered ahead"), value: String(format: "%.1f s", ahead), highlight: ahead > 10 ? .good : .warning))
        buffer.append(StatRow(label: String(localized: "Target buffer"), value: "\(Int(item.preferredForwardBufferDuration)) s"))
        if let cacheStatistics {
            buffer.append(StatRow(label: String(localized: "Player buffer"), value: String(format: "%.1f s", playerAhead)))
            buffer.append(StatRow(label: String(localized: "Cache (forward)"), value: Format.bytes(Double(cacheStatistics.cachedAheadBytes))))
            buffer.append(StatRow(label: String(localized: "Cache (total)"), value: Format.bytes(Double(cacheStatistics.cachedBytes))))
            buffer.append(StatRow(label: String(localized: "Download rate"), value: Format.bitrate(cacheStatistics.downloadRate * 8)))
            buffer.append(StatRow(label: String(localized: "Transferred"), value: Format.bytes(Double(cacheStatistics.downloadedBytes))))
            buffer.append(StatRow(label: String(localized: "Reading"),
                                  value: cacheStatistics.isDownloading ? String(localized: "Downloading") : String(localized: "Idle (buffer full)")))
            buffer.append(StatRow(label: String(localized: "Network errors"),
                                  value: cacheStatistics.lastError.map { String(localized: "\(cacheStatistics.errorCount) · last: \($0)") } ?? "0",
                                  highlight: cacheStatistics.errorCount > 0 ? .warning : .good))
        } else if let event = item.accessLog()?.events.last {
            if event.observedBitrate > 0 {
                buffer.append(StatRow(label: String(localized: "Download rate"), value: Format.bitrate(event.observedBitrate)))
            }
            if event.numberOfBytesTransferred > 0 {
                buffer.append(StatRow(label: String(localized: "Transferred"), value: Format.bytes(Double(event.numberOfBytesTransferred))))
            }
        }
        buffer.append(StatRow(label: String(localized: "Stalls"), value: "\(stallCount)", highlight: stallCount > 0 ? .warning : .good))
        buffer.append(StatRow(label: String(localized: "Likely to keep up"), value: item.isPlaybackLikelyToKeepUp ? String(localized: "Yes") : String(localized: "No"),
                              highlight: item.isPlaybackLikelyToKeepUp ? .good : .warning))
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate, let reason = player.reasonForWaitingToPlay {
            buffer.append(StatRow(label: String(localized: "Waiting"), value: reason.rawValue, highlight: .warning))
        }

        return [
            StatSection(title: String(localized: "Video"), rows: video),
            StatSection(title: String(localized: "Audio"), rows: audio),
            StatSection(title: String(localized: "Buffer"), rows: buffer),
            StatSection(title: String(localized: "Engine"), rows: [StatRow(label: String(localized: "Engine"), value: "AVFoundation (AVPlayer)")]),
        ]
    }

    private func loadTrackInfo(_ asset: AVURLAsset) async {
        guard let tracks = try? await asset.load(.tracks) else {
            return
        }
        var info: [TrackInfo] = []
        for track in tracks where track.mediaType == .video || track.mediaType == .audio {
            guard let (descriptions, frameRate, dataRate) = try? await track.load(.formatDescriptions, .nominalFrameRate, .estimatedDataRate) else {
                continue
            }
            let description = descriptions.first
            let basic = description.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
            info.append(TrackInfo(
                trackID: track.trackID,
                isVideo: track.mediaType == .video,
                codec: description.map { fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "?",
                frameRate: frameRate,
                dataRate: dataRate,
                channels: basic.map { Int($0.mChannelsPerFrame) },
                sampleRate: basic?.mSampleRate
            ))
            if track.mediaType == .video, cache != nil, (try? await track.load(.canProvideSampleCursors)) == true {
                sampleTrack = track
            }
        }
        trackInfo = info
        tracksChanged()
    }

    /// Where the file stores the video at `seconds`, so the stream cache knows exactly which bytes the playhead needs.
    private func byteOffset(at seconds: Double) -> Int? {
        guard let sampleTrack, seconds.isFinite,
              let cursor = sampleTrack.makeSampleCursor(presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600))
        else {
            return nil
        }
        let range = cursor.currentChunkStorageRange
        return range.length > 0 ? Int(range.offset) : nil
    }

    private func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "\(code)"
    }
}

#if os(macOS)
final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer = playerLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
#else
final class PlayerLayerView: UIView {
    let playerLayer: AVPlayerLayer

    override init(frame: CGRect) {
        playerLayer = AVPlayerLayer()
        super.init(frame: frame)
        backgroundColor = .black
        layer.addSublayer(playerLayer)
        playerLayer.videoGravity = .resizeAspect
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
#endif
