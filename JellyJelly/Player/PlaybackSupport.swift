import Foundation

/// What playback can rely on, per platform.
@MainActor
enum PlaybackSupport {
    /// Whether libmpv is loaded. iOS and tvOS have no mpv, so the server transcodes what AVPlayer can't decode.
    static var hasMPV: Bool {
        #if os(macOS)
        MPVEngine.isAvailable
        #else
        false
        #endif
    }

    /// Whether items can be downloaded for offline use. The Apple TV keeps no files the system can't purge.
    nonisolated static var hasDownloads: Bool {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }
}
