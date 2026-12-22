import SwiftUI

/// The audiobooks of a library, by title, which can be filtered by dictating or scribbling.
struct AudiobooksView: View {
    var library: BaseItem

    @Environment(AppModel.self) private var app
    @State private var books: [Audiobook] = []
    @State private var isLoading = true
    @State private var failure: String?
    @State private var search = ""

    var body: some View {
        let shown = filtered
        List {
            ForEach(shown) { book in
                NavigationLink(value: WatchPage.audiobook(book.item)) {
                    ItemRow(title: book.title, subtitle: book.author, artwork: app.coverURL(of: book, width: WatchArtwork.pixels),
                            progress: book.progress, systemImage: book.isFinished ? "checkmark" : nil)
                }
                .downloadSwipe(book)
            }
        }
        .overlay {
            if isLoading, books.isEmpty {
                ProgressView()
            } else if shown.isEmpty {
                if failure != nil || (app.isOffline && search.isEmpty) {
                    LoadFailure(message: failure)
                } else {
                    EmptyMessage(title: search.isEmpty ? "No Audiobooks" : "No Results", systemImage: "books.vertical")
                }
            }
        }
        .navigationTitle(app.audiobookLibraries.count > 1 ? library.displayName : String(localized: "Audiobooks"))
        .searchable(text: $search)
        .task(id: app.refreshGeneration) {
            do {
                books = try await app.audiobooks(in: library)
                    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// Every word typed has to appear in the title or the author, ignoring case and accents.
    private var filtered: [Audiobook] {
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else {
            return books
        }
        return books.filter { book in
            let text = [book.title, book.author ?? ""].joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }
}

/// An audiobook: continue or start it, download it, and its chapters.
struct AudiobookView: View {
    /// One of the book's files, or the folder of a book made of several files.
    var seed: BaseItem

    @Environment(AppModel.self) private var app
    @Environment(WatchNavigation.self) private var navigation
    @State private var book: Audiobook?
    @State private var failure: String?

    var body: some View {
        List {
            if let book {
                header(book)
                Section("Chapters") {
                    ForEach(book.chapters) { chapter in
                        Button {
                            app.playAudiobook(book, from: chapter)
                            navigation.showNowPlaying()
                        } label: {
                            chapterRow(chapter, in: book)
                        }
                    }
                }
            } else if failure != nil {
                LoadFailure(message: failure)
                    .listRowBackground(Color.clear)
            }
        }
        .overlay {
            if book == nil, failure == nil {
                ProgressView()
            }
        }
        .navigationTitle(book?.title ?? seed.displayName)
        .task(id: app.refreshGeneration) {
            do {
                book = try await app.audiobook(for: seed)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        }
        .onChange(of: app.lastChange) { _, change in
            // Progress made while it plays, or marked elsewhere.
            if let change {
                book?.apply(change.itemId, change.userData)
            }
        }
    }

    @ViewBuilder
    private func header(_ book: Audiobook) -> some View {
        let isCurrent = app.music.book?.id == book.id
        Section {
            VStack(spacing: 4) {
                WatchArtwork(url: app.coverURL(of: book, width: WatchArtwork.pixels), size: 80)
                Text(book.title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                if let author = book.author {
                    Text(author)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text(status(of: book))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let progress = book.progress {
                    ProgressView(value: progress)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            Button {
                if isCurrent, app.music.isPlaying {
                    app.music.pause()
                } else {
                    app.playAudiobook(book)
                    navigation.showNowPlaying()
                }
            } label: {
                Label(playTitle(book, isCurrent: isCurrent), systemImage: isCurrent && app.music.isPlaying ? "pause.fill" : "play.fill")
            }
            .disabled(!book.parts.contains(where: app.isAvailable))
            if book.isStarted, !isCurrent {
                Button {
                    app.playAudiobook(book, startOver: true)
                    navigation.showNowPlaying()
                } label: {
                    Label("Start Over", systemImage: "backward.end.fill")
                }
                .disabled(!book.parts.contains(where: app.isAvailable))
            }
            DownloadRow(itemIds: book.parts.map(\.id)) {
                app.downloadAudiobook(book)
            } remove: {
                app.removeDownloads(of: book)
            }
        }
    }

    private func playTitle(_ book: Audiobook, isCurrent: Bool) -> String {
        if isCurrent, app.music.isPlaying {
            return String(localized: "Pause")
        }
        return book.isStarted && !book.isFinished ? String(localized: "Continue") : String(localized: "Play")
    }

    private func status(of book: Audiobook) -> String {
        if book.isFinished {
            return String(localized: "Finished")
        }
        if book.progress != nil {
            return String(localized: "\(Format.duration(book.duration - book.listenedSeconds)) left")
        }
        return Format.duration(book.duration)
    }

    private func chapterRow(_ chapter: BookChapter, in book: Audiobook) -> some View {
        let isCurrent = app.music.book?.id == book.id && app.music.currentChapter?.id == chapter.id
        let isDone = chapter.end <= (app.music.book?.id == book.id ? app.music.bookPosition : book.resumePosition)
        return HStack(spacing: 8) {
            if isCurrent {
                Image(systemName: "waveform")
                    .foregroundStyle(.tint)
                    .symbolEffect(.variableColor.iterative, isActive: app.music.isPlaying)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(chapter.title)
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                Text(Format.time(chapter.duration))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(isDone && !isCurrent ? 0.55 : 1)
    }
}
