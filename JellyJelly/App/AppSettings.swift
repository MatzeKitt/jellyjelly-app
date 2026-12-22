import Foundation
import Observation

enum PlayerEnginePreference: String, CaseIterable, Identifiable {
    case automatic
    case mpv
    case avPlayer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .mpv: String(localized: "Always mpv")
        case .avPlayer: String(localized: "Always AVPlayer")
        }
    }
}

enum ResumeBehavior: String, CaseIterable, Identifiable {
    case ask
    case resume
    case startOver

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ask: String(localized: "Ask every time")
        case .resume: String(localized: "Always resume")
        case .startOver: String(localized: "Always start over")
        }
    }
}

enum FeedOrder: String, CaseIterable, Identifiable {
    case uploadDate
    case dateAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .uploadDate: String(localized: "Upload date")
        case .dateAdded: String(localized: "Date added to server")
        }
    }

    var sortBy: [String] {
        switch self {
        case .uploadDate: ["PremiereDate", "DateCreated", "SortName"]
        case .dateAdded: ["DateCreated", "SortName"]
        }
    }
}

enum SegmentSkipMode: String, CaseIterable, Identifiable {
    case button
    case automatic
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .button: String(localized: "Show skip button")
        case .automatic: String(localized: "Skip automatically")
        case .off: String(localized: "Off")
        }
    }
}

enum MusicQuality: String, CaseIterable, Identifiable {
    case original
    case aac320
    case aac256
    case aac192
    case aac128

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: String(localized: "Original")
        case .aac320: String(localized: "AAC 320 kbps")
        case .aac256: String(localized: "AAC 256 kbps")
        case .aac192: String(localized: "AAC 192 kbps")
        case .aac128: String(localized: "AAC 128 kbps")
        }
    }

    /// The highest bitrate to stream, or `nil` for the original file.
    var maxBitrate: Int? {
        switch self {
        case .original: nil
        case .aac320: 320_000
        case .aac256: 256_000
        case .aac192: 192_000
        case .aac128: 128_000
        }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case german = "de"

    var id: String { rawValue }

    /// Language names stay in their own language, so they're recognizable whichever one is active.
    var title: String {
        switch self {
        case .system: String(localized: "System Language (\(Self.systemDefault.title))")
        case .english: "English"
        case .german: "Deutsch"
        }
    }

    /// The language actually shown: the system default for `.system`.
    var resolved: AppLanguage {
        self == .system ? Self.systemDefault : self
    }

    /// The first of the system's preferred languages the app supports, falling back to English like macOS does.
    /// Reads the global domain, because `Locale.preferredLanguages` includes the app's own override.
    static var systemDefault: AppLanguage {
        let preferred = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
            ?? Locale.preferredLanguages
        let supported = Bundle.main.localizations.filter { $0 != "Base" }
        let match = Bundle.preferredLocalizations(from: supported, forPreferences: preferred).first
        return match.flatMap { AppLanguage(rawValue: Locale.Language(identifier: $0).languageCode?.identifier ?? $0) } ?? .english
    }
}

/// User preferences, persisted in `UserDefaults` and synced through iCloud (see `SettingsSync`).
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    /// Whether this device syncs its settings with the user's other devices. Kept per device, so it isn't synced.
    var syncsWithICloud: Bool { didSet { SettingsSync.shared.setEnabled(syncsWithICloud) } }

    var theme: ThemeScheme { didSet { save(theme.rawValue, forKey: "theme") } }

    /// The interface language. Stored as the app's `AppleLanguages`, the same value System Settings writes
    /// for per-app languages, so it takes effect on the next launch.
    var language: AppLanguage {
        didSet {
            if language == .system {
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([language.rawValue], forKey: "AppleLanguages")
            }
            SettingsSync.shared.push("language")
        }
    }
    /// The language the running app was launched with.
    let launchLanguage: AppLanguage
    /// Whether the chosen language differs from the one on screen, which only a relaunch applies.
    var languageNeedsRestart: Bool { language.resolved != launchLanguage.resolved }

    /// Library IDs treated as YouTube channel libraries. Empty means auto-detect by name.
    var youTubeLibraryIds: [String] { didSet { save(youTubeLibraryIds, forKey: "youTubeLibraryIds") } }
    var feedOrder: FeedOrder { didSet { save(feedOrder.rawValue, forKey: "feedOrder") } }
    var feedOldestFirst: Bool { didSet { save(feedOldestFirst, forKey: "feedOldestFirst") } }
    var feedIncludeWatched: Bool { didSet { save(feedIncludeWatched, forKey: "feedIncludeWatched") } }
    var hideYouTubeFromShelves: Bool { didSet { save(hideYouTubeFromShelves, forKey: "hideYouTubeFromShelves") } }

    var enginePreference: PlayerEnginePreference { didSet { save(enginePreference.rawValue, forKey: "enginePreference") } }
    /// Lets the server transcode files the selected player can't decode, instead of failing to play them.
    var allowTranscoding: Bool { didSet { save(allowTranscoding, forKey: "allowTranscoding") } }
    /// Whether the server transcodes what the player can't decode. Always on iOS, which has no mpv to fall back to.
    var transcodingEnabled: Bool {
        #if os(macOS)
        allowTranscoding
        #else
        true
        #endif
    }
    var resumeBehavior: ResumeBehavior { didSet { save(resumeBehavior.rawValue, forKey: "resumeBehavior") } }
    /// How far ahead the player buffers, in seconds.
    var bufferAheadSeconds: Int { didSet { save(bufferAheadSeconds, forKey: "bufferAheadSeconds") } }
    /// Upper bound for mpv's in-memory demuxer cache, in MiB.
    var cacheSizeMB: Int { didSet { save(cacheSizeMB, forKey: "cacheSizeMB") } }
    /// Seconds to buffer before starting and after a stall.
    var prebufferSeconds: Int { didSet { save(prebufferSeconds, forKey: "prebufferSeconds") } }
    var hardwareDecoding: Bool { didSet { save(hardwareDecoding, forKey: "hardwareDecoding") } }
    var autoplayNext: Bool { didSet { save(autoplayNext, forKey: "autoplayNext") } }
    var segmentSkip: SegmentSkipMode { didSet { save(segmentSkip.rawValue, forKey: "segmentSkip") } }
    /// Seconds the skip buttons and shortcuts of the video player jump back and forward.
    var videoSkipBack: Double { didSet { save(videoSkipBack, forKey: "videoSkipBack") } }
    var videoSkipForward: Double { didSet { save(videoSkipForward, forKey: "videoSkipForward") } }
    var openPlayerFullScreen: Bool { didSet { save(openPlayerFullScreen, forKey: "openPlayerFullScreen") } }
    /// Moves a playing video into picture in picture while another app is active.
    var autoPictureInPicture: Bool { didSet { save(autoPictureInPicture, forKey: "autoPictureInPicture") } }
    var showStatsOnStart: Bool { didSet { save(showStatsOnStart, forKey: "showStatsOnStart") } }
    var preferredAudioLanguage: String { didSet { save(preferredAudioLanguage, forKey: "preferredAudioLanguage") } }
    var preferredSubtitleLanguage: String { didSet { save(preferredSubtitleLanguage, forKey: "preferredSubtitleLanguage") } }
    var subtitlesEnabled: Bool { didSet { save(subtitlesEnabled, forKey: "subtitlesEnabled") } }
    var subtitleScale: Double { didSet { save(subtitleScale, forKey: "subtitleScale") } }
    var volume: Double { didSet { save(volume, forKey: "volume") } }
    var musicQuality: MusicQuality { didSet { save(musicQuality.rawValue, forKey: "musicQuality") } }
    /// Music keeps its own volume, since songs tend to be mastered louder than videos.
    var musicVolume: Double { didSet { save(musicVolume, forKey: "musicVolume") } }
    /// The playback speed of audiobooks, e.g. 1.25.
    var audiobookRate: Double { didSet { save(audiobookRate, forKey: "audiobookRate") } }
    /// Seconds the skip buttons of audiobooks jump back and forward.
    var audiobookSkipBack: Double { didSet { save(audiobookSkipBack, forKey: "audiobookSkipBack") } }
    var audiobookSkipForward: Double { didSet { save(audiobookSkipForward, forKey: "audiobookSkipForward") } }
    var sidebarCollapsed: Bool { didSet { save(sidebarCollapsed, forKey: "sidebarCollapsed") } }

    #if os(watchOS)
    private static let defaultMusicVolume = 100.0
    #else
    private static let defaultMusicVolume = 80.0
    #endif

    private init() {
        defaults.register(defaults: [
            "feedIncludeWatched": false,
            "hideYouTubeFromShelves": true,
            "bufferAheadSeconds": 180,
            "cacheSizeMB": 1024,
            "prebufferSeconds": 3,
            "hardwareDecoding": true,
            "allowTranscoding": false,
            "autoplayNext": true,
            "videoSkipBack": 10.0,
            "videoSkipForward": 10.0,
            "openPlayerFullScreen": false,
            "autoPictureInPicture": true,
            "showStatsOnStart": false,
            "subtitlesEnabled": false,
            "subtitleScale": 1.0,
            "volume": 100.0,
            // The watch sets it with the Digital Crown, as its only volume.
            "musicVolume": Self.defaultMusicVolume,
            "audiobookRate": 1.0,
            "audiobookSkipBack": 15.0,
            "audiobookSkipForward": 30.0,
            "sidebarCollapsed": false,
        ])
        theme = ThemeScheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .violetSignal
        // Only the app's own domain counts; `defaults.stringArray` would fall back to the system languages.
        let languages = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String]
        let code = languages?.first.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
        launchLanguage = code.flatMap(AppLanguage.init(rawValue:)) ?? .system
        language = launchLanguage
        youTubeLibraryIds = defaults.stringArray(forKey: "youTubeLibraryIds") ?? []
        feedOrder = FeedOrder(rawValue: defaults.string(forKey: "feedOrder") ?? "") ?? .uploadDate
        feedOldestFirst = defaults.bool(forKey: "feedOldestFirst")
        feedIncludeWatched = defaults.bool(forKey: "feedIncludeWatched")
        hideYouTubeFromShelves = defaults.bool(forKey: "hideYouTubeFromShelves")
        enginePreference = PlayerEnginePreference(rawValue: defaults.string(forKey: "enginePreference") ?? "") ?? .automatic
        allowTranscoding = defaults.bool(forKey: "allowTranscoding")
        resumeBehavior = ResumeBehavior(rawValue: defaults.string(forKey: "resumeBehavior") ?? "") ?? .ask
        bufferAheadSeconds = defaults.integer(forKey: "bufferAheadSeconds")
        cacheSizeMB = defaults.integer(forKey: "cacheSizeMB")
        prebufferSeconds = defaults.integer(forKey: "prebufferSeconds")
        hardwareDecoding = defaults.bool(forKey: "hardwareDecoding")
        autoplayNext = defaults.bool(forKey: "autoplayNext")
        segmentSkip = SegmentSkipMode(rawValue: defaults.string(forKey: "segmentSkip") ?? "") ?? .button
        videoSkipBack = Self.skipInterval(forKey: "videoSkipBack", in: defaults)
        videoSkipForward = Self.skipInterval(forKey: "videoSkipForward", in: defaults)
        openPlayerFullScreen = defaults.bool(forKey: "openPlayerFullScreen")
        autoPictureInPicture = defaults.bool(forKey: "autoPictureInPicture")
        showStatsOnStart = defaults.bool(forKey: "showStatsOnStart")
        preferredAudioLanguage = defaults.string(forKey: "preferredAudioLanguage") ?? ""
        preferredSubtitleLanguage = defaults.string(forKey: "preferredSubtitleLanguage") ?? ""
        subtitlesEnabled = defaults.bool(forKey: "subtitlesEnabled")
        subtitleScale = defaults.double(forKey: "subtitleScale")
        volume = defaults.double(forKey: "volume")
        #if os(watchOS)
        // The watch's connection is slow, often through the iPhone, and streaming takes its battery.
        musicQuality = MusicQuality(rawValue: defaults.string(forKey: "musicQuality") ?? "") ?? .aac256
        #else
        musicQuality = MusicQuality(rawValue: defaults.string(forKey: "musicQuality") ?? "") ?? .original
        #endif
        musicVolume = defaults.double(forKey: "musicVolume")
        audiobookRate = defaults.double(forKey: "audiobookRate")
        audiobookSkipBack = Self.skipInterval(forKey: "audiobookSkipBack", in: defaults)
        audiobookSkipForward = Self.skipInterval(forKey: "audiobookSkipForward", in: defaults)
        sidebarCollapsed = defaults.bool(forKey: "sidebarCollapsed")
        syncsWithICloud = SettingsSync.shared.isEnabled
        SettingsSync.shared.register(syncedSettings)
    }

    /// Saves a setting on this device and, if it's synced, to iCloud.
    private func save(_ value: Any, forKey key: String) {
        defaults.set(value, forKey: key)
        SettingsSync.shared.push(key)
    }

    /// The settings synced with the user's other devices: those this device offers. Volumes and whether the sidebar is
    /// collapsed are left out, as they belong to the device rather than being settings, and so is the streaming quality
    /// of music, which depends on each device's connection.
    private var syncedSettings: [SettingsSync.Setting] {
        var settings: [SettingsSync.Setting] = [
            .init("theme", of: self, \.theme),
            .init("audiobookRate", of: self, \.audiobookRate) { PlaybackSpeed.options.contains($0) },
            .init("audiobookSkipBack", of: self, \.audiobookSkipBack) { Self.skipIntervals.contains($0) },
            .init("audiobookSkipForward", of: self, \.audiobookSkipForward) { Self.skipIntervals.contains($0) },
        ]
        #if !os(watchOS)
        settings += [
            .init("youTubeLibraryIds", of: self, \.youTubeLibraryIds),
            .init("feedOrder", of: self, \.feedOrder),
            .init("feedOldestFirst", of: self, \.feedOldestFirst),
            .init("feedIncludeWatched", of: self, \.feedIncludeWatched),
            .init("hideYouTubeFromShelves", of: self, \.hideYouTubeFromShelves),
            .init("resumeBehavior", of: self, \.resumeBehavior),
            .init("videoSkipBack", of: self, \.videoSkipBack) { Self.skipIntervals.contains($0) },
            .init("videoSkipForward", of: self, \.videoSkipForward) { Self.skipIntervals.contains($0) },
            .init("autoplayNext", of: self, \.autoplayNext),
            .init("segmentSkip", of: self, \.segmentSkip),
            .init("autoPictureInPicture", of: self, \.autoPictureInPicture),
            .init("showStatsOnStart", of: self, \.showStatsOnStart),
            .init("bufferAheadSeconds", of: self, \.bufferAheadSeconds) { (30...900).contains($0) },
            .init("prebufferSeconds", of: self, \.prebufferSeconds) { (1...15).contains($0) },
            .init("preferredAudioLanguage", of: self, \.preferredAudioLanguage),
            .init("subtitlesEnabled", of: self, \.subtitlesEnabled),
            .init("preferredSubtitleLanguage", of: self, \.preferredSubtitleLanguage),
            .init("subtitleScale", of: self, \.subtitleScale) { (0.6...2.0).contains($0) },
        ]
        #endif
        #if os(macOS)
        settings += [
            // The other devices take the language from the system.
            .init("language", localKey: "AppleLanguages", of: self, \.language),
            .init("enginePreference", of: self, \.enginePreference),
            .init("openPlayerFullScreen", of: self, \.openPlayerFullScreen),
            .init("hardwareDecoding", of: self, \.hardwareDecoding),
            .init("allowTranscoding", of: self, \.allowTranscoding),
            .init("cacheSizeMB", of: self, \.cacheSizeMB) { (128...4096).contains($0) },
        ]
        #endif
        return settings
    }

    /// The skip intervals to choose from: only those SF Symbols has a numbered symbol for.
    static let skipIntervals: [Double] = [5, 10, 15, 30, 45, 60, 90]

    /// A saved skip interval, or the default if it's no longer offered, like 20 seconds.
    private static func skipInterval(forKey key: String, in defaults: UserDefaults) -> Double {
        if !skipIntervals.contains(defaults.double(forKey: key)) {
            defaults.removeObject(forKey: key)
        }
        return defaults.double(forKey: key)
    }

    /// The SF Symbol for skipping by an interval, with the number in it where one exists.
    static func skipSymbol(_ seconds: Double, forward: Bool) -> String {
        let base = forward ? "goforward" : "gobackward"
        let value = Int(seconds)
        return [5, 10, 15, 30, 45, 60, 75, 90].contains(value) ? "\(base).\(value)" : base
    }
}

#if os(macOS)
/// The Mac app's settings from before it moved to the bundle identifier `com.kittmedia.JellyJelly`. macOS keeps
/// settings per identifier, so they're copied over once, keeping the server, the user, and every preference.
enum LegacySettings {
    private static let identifier = "media.kitt.JellyJelly"
    private static let migratedKey = "migratedLegacySettings"

    static func migrate() {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier != identifier,
              !defaults.bool(forKey: migratedKey)
        else {
            return
        }
        defer { defaults.set(true, forKey: migratedKey) }
        guard let legacy = defaults.persistentDomain(forName: identifier) else {
            return
        }
        for (key, value) in legacy where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}
#endif
