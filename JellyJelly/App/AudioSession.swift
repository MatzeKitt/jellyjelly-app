#if os(iOS) || os(tvOS)
import AVFoundation

/// Configures the shared audio session on iOS and tvOS, which decides how playback mixes with other apps and keeps running in the background.
enum AudioSession {
    enum Usage {
        case video
        case music
        case spokenAudio
    }

    static func activate(for usage: Usage) {
        let session = AVAudioSession.sharedInstance()
        let (mode, policy): (AVAudioSession.Mode, AVAudioSession.RouteSharingPolicy) = switch usage {
        #if os(tvOS)
        case .video: (.moviePlayback, .default)
        #else
        case .video: (.moviePlayback, .longFormVideo)
        #endif
        case .music: (.default, .longFormAudio)
        case .spokenAudio: (.spokenAudio, .longFormAudio)
        }
        try? session.setCategory(.playback, mode: mode, policy: policy)
        // Activating waits for the audio system, which would block the main thread.
        if #available(iOS 27, tvOS 27, *) {
            session.activate(options: []) { _, _ in }
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                try? session.setActive(true)
            }
        }
    }
}
#endif
