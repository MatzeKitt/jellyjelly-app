import Foundation

// Formatting shared by every platform, the Apple Watch included, which has no video player.

enum Format {
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else {
            return "--:--"
        }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes >= 60 {
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? String(localized: "\(hours)h") : String(localized: "\(hours)h \(rest)m")
        }
        return String(localized: "\(max(minutes, 1))m")
    }

    static func bytes(_ value: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .binary)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        String(localized: "\(bytes(bytesPerSecond))/s", comment: "A download speed, like “2.4 MB/s”")
    }

    static func bitrate(_ bitsPerSecond: Double) -> String {
        if bitsPerSecond >= 1_000_000 {
            return String(localized: "\(bitsPerSecond / 1_000_000, format: .number.precision(.fractionLength(1))) Mbps")
        }
        return String(localized: "\(bitsPerSecond / 1000, format: .number.precision(.fractionLength(0))) kbps")
    }

    static func relativeDay(_ date: Date?) -> String? {
        guard let date else {
            return nil
        }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day ?? 0
        switch days {
        case ..<0: return date.formatted(date: .abbreviated, time: .omitted)
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Yesterday")
        case 2..<7: return String(localized: "\(days) days ago")
        case 7..<31: return String(localized: "\(days / 7) weeks ago")
        case 31..<61: return String(localized: "\(1) months ago")
        case 61..<365: return String(localized: "\(days / 30) months ago")
        default: return String(localized: "\(days / 365) years ago")
        }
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

    /// The file format a subtitle stream is saved and loaded in.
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

func channelDescription(_ channels: Int) -> String {
    switch channels {
    case 1: String(localized: "Mono")
    case 2: String(localized: "Stereo")
    case 6: "5.1"
    case 8: "7.1"
    default: String(localized: "\(channels) ch", comment: "Number of audio channels")
    }
}

/// The speeds offered for audiobooks.
enum PlaybackSpeed {
    static let options: [Double] = [0.75, 0.9, 1, 1.1, 1.2, 1.25, 1.3, 1.5, 1.75, 2, 2.5, 3]

    static func label(_ rate: Double) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}
