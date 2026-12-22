import Foundation

enum EngineKind: String {
    case avPlayer = "AVPlayer"
    case mpv = "mpv"
}

struct ExternalSubtitle: Hashable {
    var url: URL
    var title: String
    var language: String?
    var isDefault: Bool
}

/// Everything an engine needs to open a file.
struct PlaybackSource {
    var url: URL
    var headers: [String: String]
    var startAt: Double
    var externalSubtitles: [ExternalSubtitle]
    var bufferAheadSeconds: Int
    var cacheSizeMB: Int
    var prebufferSeconds: Int
    var hardwareDecoding: Bool
    var preferredAudioLanguage: String
    var preferredSubtitleLanguage: String
    var subtitlesEnabled: Bool
    var volume: Double
    /// An HLS stream the server transcodes, rather than a single file.
    var isTranscoded = false
}

struct TrackOption: Identifiable, Hashable {
    var id: String
    var title: String
    var detail: String?
    var isSelected: Bool
}

struct StatRow: Identifiable, Hashable {
    var id: String { label }
    var label: String
    var value: String
    var highlight: Highlight = .none

    enum Highlight: Hashable {
        case none
        case good
        case warning
    }
}

struct StatSection: Identifiable, Hashable {
    var id: String { title }
    var title: String
    var rows: [StatRow]
}

enum EngineEvent {
    case loaded(duration: Double?)
    case time(Double)
    case duration(Double)
    case paused(Bool)
    /// `progress` is 0...1 while refilling the buffer, when the engine knows it.
    case buffering(Bool, progress: Double?)
    /// Seconds of media buffered ahead of the playhead.
    case bufferedAhead(Double)
    case tracksChanged
    case ended
    case failed(String)
}

@MainActor
protocol PlaybackEngine: AnyObject {
    var kind: EngineKind { get }
    var videoView: PlatformView { get }
    var onEvent: ((EngineEvent) -> Void)? { get set }

    func load(_ source: PlaybackSource)
    func play()
    func pause()
    func seek(to seconds: Double)
    func setRate(_ rate: Double)
    func setVolume(_ volume: Double)
    func setMuted(_ muted: Bool)

    var audioTracks: [TrackOption] { get }
    /// Subtitle tracks rendered by the engine itself. Empty if the app renders subtitles.
    var subtitleTracks: [TrackOption] { get }
    var rendersSubtitles: Bool { get }
    func selectAudioTrack(_ id: String)
    func selectSubtitleTrack(_ id: String?)
    func setSubtitleScale(_ scale: Double)

    /// Engine-specific diagnostics for the stats overlay.
    func collectStats() -> [StatSection]
    func stop()
}
