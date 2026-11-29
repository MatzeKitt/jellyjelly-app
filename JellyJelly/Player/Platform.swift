#if os(macOS)
import AppKit

typealias PlatformView = NSView
typealias PlatformTextContentType = NSTextContentType
#else
import UIKit

typealias PlatformView = UIView
typealias PlatformTextContentType = UITextContentType
#endif

/// What playback can rely on, per platform.
@MainActor
enum PlaybackSupport {
    /// Whether libmpv is loaded. iOS has no mpv, so the server transcodes what AVPlayer can't decode.
    static var hasMPV: Bool {
        #if os(macOS)
        MPVEngine.isAvailable
        #else
        false
        #endif
    }
}

func channelDescription(_ channels: Int) -> String {
    switch channels {
    case 1: String(localized: "Mono")
    case 2: String(localized: "Stereo")
    case 6: "5.1"
    case 8: "7.1"
    default: String(localized: "\(channels) ch", comment: "Number of audio channels")
    }
}

/// Picks the Mac or the touch version of text that tells how to reach something, like "Right-click" or "Touch and hold".
func platformText(mac: @autoclosure () -> String, touch: @autoclosure () -> String) -> String {
    #if os(macOS)
    mac()
    #else
    touch()
    #endif
}
