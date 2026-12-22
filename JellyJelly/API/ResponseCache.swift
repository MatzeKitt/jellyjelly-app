import CryptoKit
import Foundation

/// The server's answers to browsing requests, kept on disk per user, so pages can show them while
/// the server can't be reached.
final class ResponseCache: @unchecked Sendable {
    /// Older answers are deleted once all of them together take more space than this.
    #if os(watchOS)
    static let maxBytes: Int64 = 50 * 1024 * 1024
    #else
    static let maxBytes: Int64 = 200 * 1024 * 1024
    #endif

    /// Query parameters that only change how much of an item comes back, not which items, so pages asking
    /// for different details share one saved answer.
    private static let ignoredParameters: Set<String> = ["fields", "enableuserdata", "enabletotalrecordcount"]

    private let directory: URL
    private let queue = DispatchQueue(label: "JellyJelly.ResponseCache", qos: .utility)

    static var baseDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "JellyJelly/Responses", directoryHint: .isDirectory)
    }

    init(userId: String) {
        directory = Self.baseDirectory.appending(path: userId, directoryHint: .isDirectory)
    }

    func data(for url: URL) -> Data? {
        try? Data(contentsOf: fileURL(for: url))
    }

    func store(_ data: Data, for url: URL) {
        let file = fileURL(for: url)
        let directory = directory
        queue.async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    /// Deletes the least recently saved answers until the rest fit into `maxBytes`.
    func prune() {
        let directory = directory
        queue.async {
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
            guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else {
                return
            }
            var entries = files.compactMap { file -> (url: URL, size: Int64, date: Date)? in
                guard let values = try? file.resourceValues(forKeys: keys) else {
                    return nil
                }
                return (file, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
            }
            var total = entries.reduce(0) { $0 + $1.size }
            guard total > Self.maxBytes else {
                return
            }
            entries.sort { $0.date < $1.date }
            for entry in entries where total > Self.maxBytes {
                try? FileManager.default.removeItem(at: entry.url)
                total -= entry.size
            }
        }
    }

    func removeAll() {
        let directory = directory
        queue.async {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func fileURL(for url: URL) -> URL {
        directory.appending(path: Self.key(for: url))
    }

    /// The path with the query parameters that select items, in a fixed order, hashed into a file name.
    static func key(for url: URL) -> String {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = (components?.queryItems ?? [])
            .filter { !ignoredParameters.contains($0.name.lowercased()) }
            .map { "\($0.name.lowercased())=\($0.value ?? "")" }
            .sorted()
            .joined(separator: "&")
        let raw = (components?.path ?? url.path) + "?" + query
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
