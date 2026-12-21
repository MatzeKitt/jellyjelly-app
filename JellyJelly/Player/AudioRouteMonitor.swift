import AVFoundation
#if os(macOS)
import CoreAudio
#endif

/// Logs where audio goes while a video plays, and every change of it, such as headphones that disconnect,
/// since that can silence a video while the player plays on.
final class AudioRouteMonitor {
    private static let category = "Audio"

    #if os(macOS)
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private let listener: AudioObjectPropertyListenerBlock = { _, _ in
        PlaybackLog.shared.log(AudioRouteMonitor.category, "Default output changed to \(AudioRouteMonitor.defaultOutput)", level: .warning)
    }

    init() {
        PlaybackLog.shared.log(Self.category, "Output: \(Self.defaultOutput)")
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.global(qos: .utility), listener)
    }

    deinit {
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.global(qos: .utility), listener)
    }

    /// The name and sample rate of the output macOS plays to.
    private static var defaultOutput: String {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            return "unknown"
        }
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioObjectPropertyName
        let deviceName = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr
            ? name?.takeRetainedValue() as String? : nil
        var rate = Float64(0)
        size = UInt32(MemoryLayout<Float64>.size)
        address.mSelector = kAudioDevicePropertyNominalSampleRate
        let hasRate = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr
        return (deviceName ?? "device \(device)") + (hasRate ? String(format: " at %.0f Hz", rate) : "")
    }
    #else
    private var tokens: [NSObjectProtocol] = []

    init() {
        let session = AVAudioSession.sharedInstance()
        PlaybackLog.shared.log(Self.category, "Output: \(Self.describe(session.currentRoute)), \(session.category.rawValue), \(session.mode.rawValue)")
        let center = NotificationCenter.default
        tokens = [
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) { note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
                PlaybackLog.shared.log(Self.category, "Route changed (\(reason.map(Self.describe) ?? "unknown reason")): \(Self.describe(session.currentRoute))",
                                       level: .warning)
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
                let message = switch type {
                case .began: "Interrupted by another app or the system"
                case .ended: "Interruption ended" + (options?.contains(.shouldResume) == true ? ", may resume" : "")
                default: "Interruption of unknown type"
                }
                PlaybackLog.shared.log(Self.category, message, level: .warning)
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereLostNotification, object: session, queue: nil) { _ in
                PlaybackLog.shared.log(Self.category, "The system's media services stopped", level: .error)
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil) { _ in
                PlaybackLog.shared.log(Self.category, "The system's media services were restarted", level: .error)
            },
        ]
    }

    deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
    }

    private static func describe(_ route: AVAudioSessionRouteDescription) -> String {
        let outputs = route.outputs.map { "\($0.portName) (\($0.portType.rawValue))" }
        return outputs.isEmpty ? "no output" : outputs.joined(separator: ", ")
    }

    private static func describe(_ reason: AVAudioSession.RouteChangeReason) -> String {
        switch reason {
        case .newDeviceAvailable: "new device"
        case .oldDeviceUnavailable: "device gone"
        case .categoryChange: "category changed"
        case .override: "override"
        case .wakeFromSleep: "wake from sleep"
        case .noSuitableRouteForCategory: "no suitable route"
        case .routeConfigurationChange: "configuration changed"
        default: "reason \(reason.rawValue)"
        }
    }
    #endif
}
