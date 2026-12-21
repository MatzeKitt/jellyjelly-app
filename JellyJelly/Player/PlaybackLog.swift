import Foundation
import os

/// What happened while each video played, kept on disk so problems like audio that drops out or a video that
/// stops loading can be traced afterwards.
///
/// Every video gets a file of its own, and the newest `maxSessions` are kept. Each line is mirrored to the
/// unified log, readable with `log stream --level info --predicate 'subsystem == "media.kitt.JellyJelly"'`.
/// Access tokens are removed before anything is written.
final class PlaybackLog: @unchecked Sendable {
    enum Level {
        case info
        case warning
        case error

        fileprivate var osLogType: OSLogType {
            switch self {
            case .info: .info
            case .warning: .default
            case .error: .error
            }
        }

        fileprivate var label: String {
            switch self {
            case .info: ""
            case .warning: "WARNING "
            case .error: "ERROR "
            }
        }
    }

    /// The log of one video.
    struct Session: Identifiable, Hashable {
        var url: URL
        var title: String
        var date: Date
        var size: Int

        var id: URL { url }
    }

    static let shared = PlaybackLog()

    static let maxSessions = 30
    /// The most a Jellyfin server accepts as one client log.
    static let maxUploadBytes = 1_000_000
    /// A video's log stops growing at this size, so a loop that logs too much can't fill the disk.
    private static let maxSessionBytes = 8 << 20
    private static let subsystem = "media.kitt.JellyJelly"
    private static let secrets = try! NSRegularExpression(pattern: #"(?i)(api_?key|token)=("?)[^&\s",]+"#)

    static var directory: URL {
        #if os(macOS)
        // Where Console lists the logs of apps, too.
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appending(path: "Logs/JellyJelly/Playback", directoryHint: .isDirectory)
        #else
        // The TV only keeps files in the caches.
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "JellyJelly/PlaybackLogs", directoryHint: .isDirectory)
        #endif
    }

    /// All state below is confined to this queue, which also keeps the lines in the order they were logged.
    private let queue = DispatchQueue(label: "media.kitt.JellyJelly.playback-log", qos: .utility)
    private var file: FileHandle?
    private var fileURL: URL?
    private var writtenBytes = 0
    private var loggers: [String: Logger] = [:]

    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    /// Starts every file name, so the names sort by date.
    private static let fileNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()

    private init() {}

    // MARK: - Writing

    /// Starts the file of a video; lines logged from now on go there.
    func beginSession(title: String) {
        let date = Date()
        queue.async { [self] in
            closeFile()
            let directory = Self.directory
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            removeSessions(keepingNewest: Self.maxSessions - 1)
            let name = "\(Self.fileNameFormatter.string(from: date)) \(Self.fileNameSafe(title))"
            var url = directory.appending(path: name + ".log")
            if FileManager.default.fileExists(atPath: url.path) {
                url = directory.appending(path: name + " \(UUID().uuidString.prefix(4)).log")
            }
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                return
            }
            file = try? FileHandle(forWritingTo: url)
            fileURL = url
            writtenBytes = 0
        }
    }

    /// Closes the current video's file. Lines logged until the next video starts only go to the unified log.
    func endSession() {
        queue.async { [self] in
            closeFile()
        }
    }

    /// Logs a line, or several, of the current video.
    ///
    /// - Parameter category: Where it comes from, like `Player`, `AVPlayer`, `mpv`, or `Cache`.
    func log(_ category: String, _ message: String, level: Level = .info) {
        let date = Date()
        queue.async { [self] in
            let text = Self.redacted(message)
            logger(for: category).log(level: level.osLogType, "\(text, privacy: .public)")
            write("\(timeFormatter.string(from: date)) [\(category)] \(level.label)\(text.replacingOccurrences(of: "\n", with: "\n    "))\n")
        }
    }

    private func write(_ line: String) {
        guard let file else {
            return
        }
        let data = Data(line.utf8)
        guard writtenBytes + data.count <= Self.maxSessionBytes else {
            try? file.write(contentsOf: Data("Log truncated: it reached \(Self.maxSessionBytes >> 20) MB.\n".utf8))
            closeFile()
            return
        }
        do {
            try file.write(contentsOf: data)
            writtenBytes += data.count
        } catch {
            closeFile()
        }
    }

    private func closeFile() {
        try? file?.close()
        file = nil
        fileURL = nil
    }

    private func logger(for category: String) -> Logger {
        if let logger = loggers[category] {
            return logger
        }
        let logger = Logger(subsystem: Self.subsystem, category: category)
        loggers[category] = logger
        return logger
    }

    /// The text with access tokens, as in stream URLs and authorization headers, taken out.
    static func redacted(_ text: String) -> String {
        secrets.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1=$2…")
    }

    private static func fileNameSafe(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.newlines).union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return String((cleaned.isEmpty ? "Video" : cleaned).prefix(80))
    }

    /// An error with its domain, code, and the errors that caused it, which its localized description leaves out.
    static func describe(_ error: Error?) -> String {
        guard let error = error as NSError? else {
            return "no error"
        }
        var text = "\(error.domain) \(error.code): \(error.localizedDescription)"
        if let reason = error.localizedFailureReason {
            text += " (\(reason))"
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " ← " + describe(underlying)
        }
        return text
    }

    // MARK: - Reading

    /// The logs kept, newest first, including what was logged up to now.
    func sessions() -> [Session] {
        queue.sync {
            listSessions()
        }
    }

    private func listSessions() -> [Session] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.filter { $0.pathExtension == "log" }.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            let name = url.deletingPathExtension().lastPathComponent
            let datePrefix = String(name.prefix(19))
            let date = Self.fileNameFormatter.date(from: datePrefix)
            return Session(
                url: url,
                title: date == nil ? name : String(name.dropFirst(20)),
                date: date ?? values?.creationDate ?? .distantPast,
                size: values?.fileSize ?? 0
            )
        }
        .sorted { $0.date > $1.date }
    }

    /// A log's text, shortened to what a Jellyfin server accepts, keeping its start, with what played and how,
    /// and as much of its end as fits.
    func uploadText(of session: Session) -> String? {
        // Lines still waiting to be written belong in it, too.
        queue.sync {
            try? file?.synchronize()
        }
        guard let data = try? Data(contentsOf: session.url) else {
            return nil
        }
        guard data.count > Self.maxUploadBytes else {
            return String(decoding: data, as: UTF8.self)
        }
        // Room for the note, and for the characters cut in half at both ends, which grow when replaced.
        let head = 100_000
        let tail = Self.maxUploadBytes - head - 200
        let marker = Data("\n… \(data.count - head - tail) bytes left out …\n".utf8)
        return String(decoding: data.prefix(head) + marker + data.suffix(tail), as: UTF8.self)
    }

    /// Deletes every log but the one of a video that is playing.
    func removeAll() {
        queue.sync {
            removeSessions(keepingNewest: 0)
        }
    }

    private func removeSessions(keepingNewest count: Int) {
        let old = listSessions().dropFirst(count)
        for session in old where session.url != fileURL {
            try? FileManager.default.removeItem(at: session.url)
        }
    }
}
