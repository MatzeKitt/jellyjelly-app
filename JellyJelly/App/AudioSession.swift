#if os(iOS) || os(tvOS) || os(watchOS)
import AVFoundation

/// Configures the shared audio session on iOS, tvOS, and watchOS, which decides how playback mixes with other apps and keeps running in the background.
enum AudioSession {
    enum Usage {
        case video
        case music
        case spokenAudio
    }

    /// - Parameter completion: Called with whether the session is active. On the Apple Watch, it's only active once
    ///   there are headphones or a speaker to play on, which the system asks for the first time.
    static func activate(for usage: Usage, completion: (@Sendable (Bool) -> Void)? = nil) {
        let session = AVAudioSession.sharedInstance()
        let (mode, policy): (AVAudioSession.Mode, AVAudioSession.RouteSharingPolicy) = switch usage {
        #if os(iOS)
        case .video: (.moviePlayback, .longFormVideo)
        #else
        case .video: (.moviePlayback, .default)
        #endif
        case .music: (.default, .longFormAudio)
        case .spokenAudio: (.spokenAudio, .longFormAudio)
        }
        try? session.setCategory(.playback, mode: mode, policy: policy)
        // Activating waits for the audio system, which would block the main thread.
        if #available(iOS 27, tvOS 27, *) {
            session.activate(options: []) { activated, _ in
                completion?(activated)
            }
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                completion?((try? session.setActive(true)) != nil)
            }
        }
    }
}
#endif
