import SwiftUI

/// Now Playing, laid out like the Music app's: the artwork with the title, the progress, and the buttons to play,
/// pause, and skip, with the queue or a book's chapters and the options in the bottom bar. The Digital Crown sets
/// the volume.
struct WatchNowPlayingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    private enum Sheet: Identifiable {
        case list
        case options

        var id: Self { self }
    }

    @State private var sheet: Sheet?
    /// The volume as the Digital Crown sets it, from 0 to 100.
    @State private var crownVolume = 100.0
    @State private var showsVolume = false
    @State private var hideVolume: Task<Void, Never>?

    var body: some View {
        let music = app.music
        ZStack {
            if let item = music.current {
                VStack(spacing: 0) {
                    header(item)
                    Spacer(minLength: 4)
                    buttons
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
            } else {
                EmptyMessage(title: "Not Playing", systemImage: "speaker.wave.2")
            }
        }
        // In the background, so it takes the screen's size instead of giving the page its own.
        .background {
            palette.backgroundGradient
                .ignoresSafeArea()
        }
        .overlay(alignment: .topTrailing) {
            if showsVolume {
                VolumeIndicator(level: crownVolume / 100)
                    .padding(.trailing, 2)
                    .transition(.opacity)
            }
        }
        .focusable()
        .digitalCrownRotation($crownVolume, from: 0, through: 100, by: 2, sensitivity: .medium,
                              isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crownVolume) { _, volume in
            guard volume != music.volume else {
                return
            }
            music.volume = volume
            showVolume()
        }
        .toolbar {
            if music.current != nil {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        sheet = .list
                    } label: {
                        Image(systemName: "list.bullet")
                            .foregroundStyle(palette.accent)
                    }
                    // Glass like the Music app's, instead of filled with the accent color.
                    .tint(.white.opacity(0.18))
                    .accessibilityLabel(music.book == nil ? "Queue" : "Chapters")
                    Spacer()
                    Button {
                        sheet = .options
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(palette.accent)
                    }
                    .tint(.white.opacity(0.18))
                    .accessibilityLabel("Options")
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            NavigationStack {
                switch sheet {
                case .list:
                    if let book = music.book {
                        ChaptersPage(book: book)
                    } else {
                        QueuePage()
                    }
                case .options:
                    OptionsPage()
                }
            }
        }
        .onAppear {
            crownVolume = music.volume
            // A queue restored from the last session isn't in the system's Now Playing yet, e.g. on the watch face.
            music.showInSystemNowPlaying()
        }
    }

    /// The artwork with the title and artist, or the chapter and book, and how far it played.
    private func header(_ item: BaseItem) -> some View {
        let music = app.music
        let chapter = music.book != nil ? music.currentChapter : nil
        let elapsed = chapter.map { music.bookPosition - $0.start } ?? music.position
        let length = chapter?.duration ?? music.duration
        let artwork = music.book.flatMap { app.coverURL(of: $0, width: WatchArtwork.pixels) } ?? app.artworkURL(of: item)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                WatchArtwork(url: artwork, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(music.book.map { chapter?.title ?? $0.title } ?? item.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Text((music.book.map { $0.title } ?? item.artistLine) ?? "")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            ProgressLine(value: length > 0 ? min(max(elapsed / length, 0), 1) : 0)
                .padding(.top, 6)
            HStack {
                Text(Format.time(elapsed))
                Spacer()
                Text("-" + Format.time(max(0, length - elapsed)))
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Previous, play or pause, and next; a book skips back and forward instead.
    private var buttons: some View {
        let music = app.music
        let settings = app.settings
        return HStack(spacing: 0) {
            Group {
                if music.book != nil {
                    Button {
                        music.skip(by: -settings.audiobookSkipBack)
                    } label: {
                        Image(systemName: AppSettings.skipSymbol(settings.audiobookSkipBack, forward: false))
                    }
                    .accessibilityLabel("Back \(Int(settings.audiobookSkipBack)) Seconds")
                } else {
                    Button(action: music.previous) {
                        Image(systemName: "backward.fill")
                    }
                    .accessibilityLabel("Previous")
                }
            }
            .font(.system(size: 24))
            .frame(maxWidth: .infinity)

            Button(action: music.togglePlayPause) {
                ZStack {
                    Circle()
                        .fill(palette.accent)
                    if music.isPlaying, music.isBuffering {
                        ProgressView()
                            .tint(palette.onAccent)
                    } else {
                        Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(palette.onAccent)
                    }
                }
                .frame(width: 64, height: 64)
            }
            .accessibilityLabel(music.isPlaying ? "Pause" : "Play")

            Group {
                if music.book != nil {
                    Button {
                        music.skip(by: settings.audiobookSkipForward)
                    } label: {
                        Image(systemName: AppSettings.skipSymbol(settings.audiobookSkipForward, forward: true))
                    }
                    .accessibilityLabel("Forward \(Int(settings.audiobookSkipForward)) Seconds")
                } else {
                    Button(action: music.next) {
                        Image(systemName: "forward.fill")
                    }
                    .accessibilityLabel("Next")
                    .disabled(!music.hasNext)
                }
            }
            .font(.system(size: 24))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
    }

    private func showVolume() {
        withAnimation(.easeOut(duration: 0.15)) {
            showsVolume = true
        }
        hideVolume?.cancel()
        hideVolume = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else {
                return
            }
            withAnimation(.easeIn(duration: 0.3)) {
                showsVolume = false
            }
        }
    }
}

/// A thin line that fills as the song or chapter plays.
private struct ProgressLine: View {
    var value: Double

    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.white.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(palette.accent)
                        .frame(width: proxy.size.width * value)
                }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
    }
}

/// The volume while the Digital Crown turns, next to it like in the Music app.
private struct VolumeIndicator: View {
    var level: Double

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 9))
            GeometryReader { proxy in
                Capsule()
                    .fill(.white.opacity(0.25))
                    .overlay(alignment: .bottom) {
                        Capsule()
                            .fill(.tint)
                            .frame(height: proxy.size.height * level)
                    }
            }
            .frame(width: 6, height: 60)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
    }
}

/// What played and what's up next; selecting a song plays it.
private struct QueuePage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let music = app.music
        ScrollViewReader { proxy in
            List {
                ForEach(music.entries) { entry in
                    Button {
                        music.jump(to: entry)
                    } label: {
                        SongRow(song: entry.item, artwork: app.artworkURL(of: entry.item))
                    }
                    .opacity(music.history.contains(entry) ? 0.55 : 1)
                    .disabled(!app.isAvailable(entry.item))
                    .downloadSwipe(entry.item)
                    .id(entry.id)
                }
            }
            .navigationTitle("Queue")
            .onAppear {
                if let current = music.currentEntry {
                    proxy.scrollTo(current.id, anchor: .top)
                }
            }
        }
    }
}

/// The chapters of the book; selecting one plays it.
private struct ChaptersPage: View {
    var book: Audiobook

    @Environment(AppModel.self) private var app

    var body: some View {
        let music = app.music
        let current = music.currentChapter?.id
        ScrollViewReader { proxy in
            List(book.chapters) { chapter in
                Button {
                    music.jump(to: chapter)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(chapter.title)
                            .foregroundStyle(chapter.id == current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            .lineLimit(2)
                        Text(Format.time(chapter.duration))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(chapter.end <= music.bookPosition && chapter.id != current ? 0.55 : 1)
                .id(chapter.id)
            }
            .navigationTitle("Chapters")
            .onAppear {
                if let current {
                    proxy.scrollTo(current, anchor: .top)
                }
            }
        }
    }
}

/// The speed and skip of books, shuffle and repeat of music, the sleep timer, and the favorite.
private struct OptionsPage: View {
    @Environment(AppModel.self) private var app

    private static let sleepMinutes = [5, 10, 15, 30, 45, 60, 90]

    var body: some View {
        let music = app.music
        List {
            if music.book != nil {
                Picker("Playback Speed", selection: Binding(get: { music.rate }, set: { music.setRate($0) })) {
                    ForEach(PlaybackSpeed.options, id: \.self) { rate in
                        Text(PlaybackSpeed.label(rate)).tag(rate)
                    }
                }
                HStack {
                    Button {
                        music.previousChapter()
                    } label: {
                        Image(systemName: "backward.end.fill")
                    }
                    .accessibilityLabel("Previous Chapter")
                    Button {
                        music.nextChapter()
                    } label: {
                        Image(systemName: "forward.end.fill")
                    }
                    .accessibilityLabel("Next Chapter")
                    .disabled(!music.hasNext)
                }
                .buttonStyle(.bordered)
                .listRowBackground(Color.clear)
            } else {
                Toggle("Shuffle", isOn: Binding(get: { music.isShuffled }, set: { _ in music.toggleShuffle() }))
                Picker("Repeat", selection: Binding(get: { music.repeatMode }, set: { music.setRepeatMode($0) })) {
                    Text("Off").tag(MusicPlayer.RepeatMode.off)
                    Text("All").tag(MusicPlayer.RepeatMode.all)
                    Text("One").tag(MusicPlayer.RepeatMode.one)
                }
                if let song = music.current {
                    Button {
                        app.toggleFavorite(song)
                    } label: {
                        Label(song.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: song.isFavorite ? "heart.fill" : "heart")
                    }
                    .disabled(app.isOffline)
                }
            }
            Section("Sleep Timer") {
                if let timer = music.sleepTimer {
                    HStack {
                        Label {
                            remaining(timer, isBook: music.book != nil)
                        } icon: {
                            Image(systemName: "moon.zzz.fill")
                        }
                        .foregroundStyle(.tint)
                        Spacer()
                        Button("Off") {
                            music.setSleepTimer(nil)
                        }
                        .fixedSize()
                    }
                }
                ForEach(Self.sleepMinutes, id: \.self) { minutes in
                    Button("\(minutes) Minutes") {
                        music.setSleepTimer(.at(.now.addingTimeInterval(Double(minutes) * 60)))
                    }
                }
                Button(music.book == nil ? "End of Song" : "End of Chapter") {
                    music.setSleepTimer(.endOfChapter)
                }
            }
        }
        .navigationTitle("Options")
    }

    @ViewBuilder
    private func remaining(_ timer: MusicPlayer.SleepTimer, isBook: Bool) -> some View {
        switch timer {
        case let .at(deadline):
            Text(timerInterval: Date.now...max(deadline, .now), countsDown: true)
                .monospacedDigit()
        case .endOfChapter:
            Text(isBook ? "Chapter End" : "Song End")
        }
    }
}
