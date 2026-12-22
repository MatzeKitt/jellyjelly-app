#if DEBUG
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

/// Debug-only remote control for automated UI checks.
///
/// On the Mac, post a distributed notification named `media.kitt.JellyJelly.debug` whose object is a
/// command string. In the iOS Simulator, write the commands, one per line, to `tmp/debug-command.txt` in the
/// app's data container and post the Darwin notification of the same name:
/// `xcrun simctl spawn booted notifyutil -p media.kitt.JellyJelly.debug`. Commands are e.g. `snapshot /tmp/shot.png`, `section subscriptions`, `open <itemId>`,
/// `play <itemId>`, `player pause|resume|stats|next|close|pip|back|forward|seek <seconds>|remote …`, `download <itemId>`,
/// `remove-download <itemId>`, `music play|shuffle|next|<itemId>…`, `book open|play|start-over|chapter|skip|seek|rate|sleep|finished…`,
/// `audiobooks <libraryId> /tmp/books.json`, `items <parentId> <type> /tmp/items.txt`, `state /tmp/state.json`.
@MainActor
enum DebugHooks {
    #if os(macOS)
    static func install() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("media.kitt.JellyJelly.debug"), object: nil, queue: .main) { note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated {
                run(command)
            }
        }
    }
    #else
    private static var commandFile: URL { FileManager.default.temporaryDirectory.appending(path: "debug-command.txt") }

    static func install() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        DebugHooks.runCommandFile()
                    }
                }
            },
            "media.kitt.JellyJelly.debug" as CFString, nil, .deliverImmediately
        )
    }

    private static func runCommandFile() {
        guard let text = try? String(contentsOf: commandFile, encoding: .utf8) else {
            return
        }
        try? FileManager.default.removeItem(at: commandFile)
        text.split(whereSeparator: \.isNewline).forEach { run(String($0)) }
    }
    #endif

    private static func run(_ command: String) {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = parts.first else {
            return
        }
        let argument = parts.count > 1 ? parts[1] : ""
        let app = AppModel.shared
        switch verb {
        #if os(macOS)
        case "snapshot":
            snapshot(to: argument)
        #elseif os(iOS)
        case "pull-to-refresh":
            pullToRefresh()
        #endif
        case "section":
            switch argument {
            case "home": app.section = .home
            case "subscriptions": app.section = .subscriptions
            case "search": app.section = .search
            case "favorites": app.section = .favorites
            case "downloads": app.section = .downloads
            case "settings": app.section = .settings
            case "browse": app.section = .browse
            default:
                if argument.hasPrefix("library:") {
                    app.section = .library(String(argument.dropFirst(8)))
                } else if argument.hasPrefix("music:"), let section = MusicSection(rawValue: String(argument.dropFirst(6))) {
                    app.section = .music(section)
                } else if argument.hasPrefix("audiobooks:") {
                    app.section = .audiobooks(String(argument.dropFirst(11)))
                }
            }
        case "theme":
            if let theme = ThemeScheme(rawValue: argument) {
                app.settings.theme = theme
            }
        case "open":
            Task {
                if let item = try? await app.client?.item(argument) {
                    app.open(item)
                }
            }
        case "back":
            app.goBack()
        case "play":
            // `play <itemId> [queueId,queueId,…]`
            let ids = argument.split(separator: " ").map(String.init)
            Task {
                guard let id = ids.first,
                      let item = (try? await app.client?.item(id)) ?? app.downloads.offlineCopy(of: id)?.record.item
                else {
                    return
                }
                var queue: [BaseItem] = []
                for next in ids.dropFirst().first?.split(separator: ",") ?? [] {
                    if let queued = try? await app.client?.item(String(next)) {
                        queue.append(queued)
                    }
                }
                app.play(item, queue: queue)
            }
        case "download":
            Task {
                if let item = try? await app.client?.item(argument) {
                    app.download(item)
                }
            }
        case "remove-download":
            app.downloads.remove(argument)
        case "resume-prompt":
            if let request = app.resumePrompt {
                app.resumePrompt = nil
                app.play(request.item, queue: request.queue, mode: argument == "beginning" ? .beginning : .resume)
            }
        case "player":
            guard let player = app.player else {
                return
            }
            let sub = argument.split(separator: " ").map(String.init)
            switch sub.first {
            case "pause", "resume": player.togglePause()
            case "stats": player.toggleStats()
            case "next": player.playNext()
            case "close": player.close()
            case "seek": player.seek(to: Double(sub.last ?? "0") ?? 0)
            case "back": player.skipBack()
            case "forward": player.skipForward()
            case "subtitle": player.selectSubtitle(sub.count > 1 ? sub[1] : nil)
            case "show": player.userActivity()
            case "pip": player.togglePictureInPicture()
            #if os(tvOS)
            case "remote": remote(Array(sub.dropFirst()))
            #endif
            default: break
            }
        case "music":
            music(argument)
        case "book":
            book(argument)
        case "audiobooks":
            let parts = argument.split(separator: " ").map(String.init)
            if parts.count == 2 {
                writeAudiobooks(libraryId: parts[0], to: parts[1])
            }
        case "state":
            writeState(to: argument)
        case "export-session":
            // Copies the sign-in to another simulator, which has its own keychain.
            let defaults = UserDefaults.standard
            if let server = defaults.string(forKey: "serverURL"), let userId = defaults.string(forKey: "userId"),
               let token = Keychain.get("token:\(userId)") {
                try? [server, userId, defaults.string(forKey: "userName") ?? "", token].joined(separator: "\n")
                    .write(toFile: argument, atomically: true, encoding: .utf8)
            }
        case "import-session":
            if let lines = try? String(contentsOfFile: argument, encoding: .utf8).components(separatedBy: "\n"), lines.count == 4 {
                let defaults = UserDefaults.standard
                defaults.set(lines[0], forKey: "serverURL")
                defaults.set(lines[1], forKey: "userId")
                defaults.set(lines[2], forKey: "userName")
                Keychain.set(lines[3], for: "token:\(lines[1])")
                try? FileManager.default.removeItem(atPath: argument)
                Task { await app.restoreSession() }
            }
        case "items":
            // `items <parentId> <type> <path>`: the first 30 items of that type, as `id: name` lines.
            let parts = argument.split(separator: " ").map(String.init)
            if parts.count == 3 {
                Task {
                    var query = ItemQuery()
                    query.parentId = parts[0]
                    query.includeItemTypes = [parts[1]]
                    query.limit = 30
                    let items = (try? await app.client?.items(query))?.items ?? []
                    try? items.map { "\($0.id): \($0.displayName)" }.joined(separator: "\n")
                        .write(toFile: parts[2], atomically: true, encoding: .utf8)
                }
            }
        case "quit":
            #if os(macOS)
            NSApp.terminate(nil)
            #else
            exit(0)
            #endif
        default:
            break
        }
    }

    #if os(tvOS)
    /// `player remote plain|ring <x> <y>` puts a finger on the touch surface of a remote with or without a click ring or
    /// moves it there, from -1 to 1, `player remote lift` lifts it, and `player remote down|up` clicks the surface.
    private static func remote(_ arguments: [String]) {
        let surface = TVRemoteSurface.shared
        switch arguments.first {
        case "plain", "ring":
            if arguments.count == 3, let x = Double(arguments[1]), let y = Double(arguments[2]) {
                surface.fingerMoved(to: SIMD2(x, y), kind: arguments[0] == "ring" ? .ring : .plain)
            }
        case "lift": surface.fingerMoved(to: .zero, kind: .plain)
        case "down", "up": surface.surfacePressed(arguments[0] == "down")
        default: break
        }
    }
    #endif

    /// `music play|shuffle|queue|next-up <itemId>`, `music toggle|next|previous|stop|shuffle-mode|repeat`,
    /// `music seek <seconds>`, `music volume <0–100>`, `music nowplaying|lyrics|queue-panel|close`.
    private static func music(_ argument: String) {
        let app = AppModel.shared
        let music = app.music
        let parts = argument.split(separator: " ").map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "play", "shuffle", "queue", "next-up":
            Task {
                guard let item = try? await app.client?.item(value) else {
                    return
                }
                switch parts.first {
                case "queue": app.queueMusic(item, next: false)
                case "next-up": app.queueMusic(item, next: true)
                default: app.playMusic(item, shuffle: parts.first == "shuffle")
                }
            }
        case "toggle": music.togglePlayPause()
        case "next": music.next()
        case "previous": music.previous()
        case "stop": music.stop()
        case "shuffle-mode": music.toggleShuffle()
        case "repeat": music.cycleRepeatMode()
        case "seek": music.seek(to: Double(value) ?? 0)
        case "volume": music.volume = Double(value) ?? music.volume
        case "nowplaying":
            app.nowPlayingPanel = .queue
            app.showsNowPlaying = true
        case "lyrics":
            app.nowPlayingPanel = .lyrics
            app.showsNowPlaying = true
        case "close": app.showsNowPlaying = false
        default: break
        }
    }

    /// `book open|play|start-over|from <itemId>` (a file of the book, or its folder), `book chapter <index>`,
    /// `book next|previous|toggle|stop`, `book skip <seconds>`, `book seek <bookSeconds>`, `book rate <rate>`,
    /// `book sleep <minutes>|chapter|off`, `book finished|unfinished`.
    private static func book(_ argument: String) {
        let app = AppModel.shared
        let music = app.music
        let parts = argument.split(separator: " ").map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "open", "play", "start-over", "from":
            Task {
                guard let seed = (try? await app.client?.item(value)) ?? app.downloads.records[value]?.item else {
                    return
                }
                switch parts.first {
                case "open": app.openAudiobook(seed)
                case "from": app.playAudiobook(from: seed)
                default: app.playAudiobook(seed, startOver: parts.first == "start-over")
                }
            }
        case "chapter":
            if let book = music.book, let index = Int(value), book.chapters.indices.contains(index) {
                music.jump(to: book.chapters[index])
            }
        case "next": music.next()
        case "previous": music.previous()
        case "toggle": music.togglePlayPause()
        case "stop": music.stop()
        case "skip": music.skip(by: Double(value) ?? 0)
        case "seek": music.seekBook(to: Double(value) ?? 0)
        case "rate": music.setRate(Double(value) ?? 1)
        case "sleep":
            switch value {
            case "chapter": music.setSleepTimer(.endOfChapter)
            case "off": music.setSleepTimer(nil)
            default: music.setSleepTimer(.at(.now.addingTimeInterval((Double(value) ?? 0) * 60)))
            }
        case "finished", "unfinished":
            if let book = music.book {
                app.setFinished(book, parts.first == "finished")
            }
        case "chapters":
            app.nowPlayingPanel = .chapters
            app.showsNowPlaying = true
        default: break
        }
    }

    private static func writeAudiobooks(libraryId: String, to path: String) {
        let app = AppModel.shared
        guard let library = app.audiobookLibraries.first(where: { $0.id == libraryId }) else {
            return
        }
        Task {
            let books = (try? await app.audiobooks(in: library)) ?? []
            let rows: [[String: Any]] = books.map { book in
                [
                    "id": book.id,
                    "title": book.title,
                    "author": book.author as Any,
                    "multiPart": book.isMultiPart,
                    "parts": book.parts.map(\.id),
                    "duration": book.duration,
                    "progress": book.progress as Any,
                    "finished": book.isFinished,
                    "started": book.isStarted,
                    "lastPlayed": book.lastPlayedDate.map { "\($0)" } as Any,
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        }
    }

    #if os(macOS)
    private static func snapshot(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView,
              let layer = view.layer
        else {
            return
        }
        let scale = window.backingScaleFactor
        let size = view.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return
        }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        layer.render(in: context)
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else {
            return
        }
        try? data.write(to: URL(fileURLWithPath: path))
    }
    #elseif os(iOS)
    /// Starts the pull-to-refresh of every page, as if each had been pulled down, to check where the spinner shows.
    private static func pullToRefresh() {
        NotificationCenter.default.post(name: .debugPullToRefresh, object: nil)
    }
    #endif

    private static func writeState(to path: String) {
        let app = AppModel.shared
        var state: [String: Any] = [
            "phase": "\(app.phase)",
            "section": "\(app.section)",
            "path": app.path.count,
            "libraries": app.libraries.map { "\($0.id): \($0.displayName)" },
            "channels": app.channels.map(\.displayName),
            "musicLibraries": app.musicLibraries.map { "\($0.id): \($0.displayName)" },
            "audiobookLibraries": app.audiobookLibraries.map { "\($0.id): \($0.displayName)" },
            "playlists": app.musicPlaylists.map { "\($0.id): \($0.displayName)" },
            "resumePrompt": app.resumePrompt?.item.id as Any,
            "error": app.errorMessage as Any,
            "downloads": app.downloads.records.values.map { record in
                [
                    "id": record.id,
                    "status": "\(app.downloads.status(of: record.id).map { "\($0)" } ?? "none")",
                    "received": app.downloads.progress(of: record.id)?.received as Any,
                    "bytes": record.fileBytes as Any,
                    "subtitles": record.subtitles.map(\.fileName),
                    "needsSync": record.needsSync as Any,
                ]
            },
        ]
        if let player = app.player {
            player.refreshStats()
            state["player"] = [
                "item": player.item.id,
                "phase": "\(player.phase)",
                "engine": player.engineKind?.rawValue as Any,
                "reason": player.engineReason,
                "position": player.position,
                "duration": player.duration,
                "paused": player.isPaused,
                "controls": player.controlsVisible,
                "pictureInPicture": player.isPictureInPicture,
                "pictureInPictureSupported": player.canUsePictureInPicture,
                "buffering": player.isBuffering,
                "bufferedAhead": player.bufferedAhead,
                "subtitleText": player.subtitleText as Any,
                "audio": player.audioOptions.map { "\($0.id):\($0.title):\($0.isSelected)" },
                "subtitles": player.subtitleOptions.map { "\($0.id):\($0.title):\($0.isSelected)" },
                "activeSegment": player.activeSegment?.type as Any,
                "upNext": player.upNext?.id as Any,
                "queue": player.queue.map(\.id),
                "chapters": player.chapters.count,
                "stats": player.statsSections.map { section in
                    [section.title: section.rows.map { "\($0.label)=\($0.value)" }]
                },
            ]
        }
        #if os(tvOS)
        if let player = app.player {
            state["scrub"] = player.scrub.map { scrub in
                ["position": scrub.position, "forward": scrub.scan?.forward as Any, "speed": scrub.scan?.speed as Any]
            } as Any
        }
        #endif
        let music = app.music
        if let current = music.current {
            let lyrics: Any
            switch music.lyrics {
            case .none: lyrics = "none"
            case .loading: lyrics = "loading"
            case let .loaded(lines): lyrics = lines.count
            }
            state["music"] = [
                "item": current.id,
                "title": current.displayName,
                "index": music.index,
                "queue": music.entries.map(\.item.displayName),
                "position": music.position,
                "duration": music.duration,
                "playing": music.isPlaying,
                "buffering": music.isBuffering,
                "shuffled": music.isShuffled,
                "repeat": music.repeatMode.rawValue,
                "volume": music.volume,
                "stream": music.stream?.summary as Any,
                "lyrics": lyrics,
                "nowPlayingShown": app.showsNowPlaying,
                "sleepTimer": music.sleepTimer.map { "\($0)" } as Any,
            ]
            if let book = music.book {
                state["book"] = [
                    "id": book.id,
                    "title": book.title,
                    "author": book.author as Any,
                    "parts": book.parts.count,
                    "part": music.index,
                    "chapters": book.chapters.map { "\($0.id): \($0.title) [\(Int($0.start))–\(Int($0.end))] part \($0.part)" },
                    "chapter": music.currentChapter?.id as Any,
                    "bookPosition": music.bookPosition,
                    "duration": book.duration,
                    "rate": music.rate,
                    "partsPlayed": book.parts.map(\.isPlayed),
                    "partPositions": book.parts.map(\.resumePosition),
                ]
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
#endif
