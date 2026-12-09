import SwiftUI

enum LibrarySort: String, CaseIterable, Identifiable {
    case name
    case dateAdded
    case releaseDate
    case datePlayed
    case rating
    case criticRating
    case runtime
    case latestUpload

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Title")
        case .dateAdded: String(localized: "Date Added")
        case .releaseDate: String(localized: "Release Date")
        case .datePlayed: String(localized: "Date Played")
        case .rating: String(localized: "Rating")
        case .criticRating: String(localized: "Critics' Score")
        case .runtime: String(localized: "Runtime")
        case .latestUpload: String(localized: "Latest Upload")
        }
    }

    var sortBy: [String] {
        switch self {
        case .name: ["SortName"]
        case .dateAdded: ["DateCreated", "SortName"]
        case .releaseDate: ["PremiereDate", "ProductionYear", "SortName"]
        case .datePlayed: ["DatePlayed", "SortName"]
        case .rating: ["CommunityRating", "SortName"]
        case .criticRating: ["CriticRating", "SortName"]
        case .runtime: ["Runtime", "SortName"]
        case .latestUpload: ["DateLastContentAdded", "SortName"]
        }
    }

    var defaultDescending: Bool { self != .name }
}

struct LibraryView: View {
    var library: BaseItem

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    @State private var items: [BaseItem] = []
    @State private var total = 0
    @State private var loading = false
    @State private var loaded = false
    @State private var sort = LibrarySort.name
    @State private var descending = false
    @State private var unwatchedOnly = false
    @State private var favoritesOnly = false
    @State private var genres: [String] = []
    @State private var selectedGenres: Set<String> = []
    @State private var filterText = ""
    /// The query the items were loaded with.
    @State private var loadedQueryKey: String?
    @State private var letters: [String] = []
    /// For keeping the letter index below the header.
    @State private var headerHeight: CGFloat = 0
    @State private var scrollOffset: CGFloat = 0

    private var isYouTube: Bool { app.isYouTubeLibrary(library.id) }
    private var isFolderView: Bool {
        let type = library.collectionType ?? ""
        return !["movies", "tvshows", "boxsets"].contains(type) && !isYouTube
    }

    private var itemTypes: [String] {
        switch library.collectionType {
        case "movies": [ItemType.movie]
        case "tvshows": [ItemType.series]
        case "boxsets": [ItemType.boxSet]
        default: []
        }
    }

    /// Updated after loading rather than computed, so re-rendering the page doesn't walk every loaded item.
    private func updateLetters() {
        guard sort == .name else {
            letters = []
            return
        }
        // A letter is only added once, so the index stays usable even where the server's collation
        // doesn't group letters the way indexLetter does.
        var seen: [String] = []
        for item in items {
            let letter = item.indexLetter
            if !seen.contains(letter) {
                seen.append(letter)
            }
        }
        letters = seen
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    header
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    if !loaded {
                        LoadingView().frame(height: 300)
                    } else if items.isEmpty {
                        EmptyStateView(systemImage: "tray", title: String(localized: "Nothing to show"), message: String(localized: "Try a different filter."))
                            .frame(height: 320)
                    } else {
                        grid
                        if loading {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                }
                .padding(.bottom, 60)
            }
            .scrollIndicators(.never)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                scrollOffset = offset
            }
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .trailing) {
                if letters.count > 3 {
                    LetterIndex(letters: letters) { letter in
                        if let target = items.first(where: { $0.indexLetter == letter }) {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(target.id, anchor: .top)
                            }
                        }
                    }
                    .padding(.trailing, 8)
                    // Centered in the space below the header, so it doesn't cover the filters, and following
                    // the header up as it scrolls away.
                    .frame(maxHeight: .infinity)
                    .padding(.top, max(0, headerHeight - scrollOffset))
                }
            }
        }
        .onAppear {
            if isYouTube, !loaded {
                sort = .latestUpload
                descending = true
            }
        }
        .pullToRefresh {
            await load(reset: true)
        }
        .task(id: reloadKey) {
            await load(reset: true)
        }
        .task(id: library.id) {
            if !isFolderView, let client = app.client {
                genres = ((try? await client.genres(parentId: library.id)) ?? []).compactMap(\.name)
            }
        }
        .onChange(of: app.lastChange) { _, change in
            items.apply(change)
        }
    }

    private var reloadKey: String {
        "\(queryKey)|\(app.refreshGeneration)"
    }

    /// What the items are fetched by. Unchanged on a refresh, which then keeps the page as long as it was.
    private var queryKey: String {
        "\(library.id)|\(sort.rawValue)|\(descending)|\(unwatchedOnly)|\(favoritesOnly)|\(selectedGenres.sorted())|\(filterText)"
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(title: library.displayName, subtitle: total > 0
                ? (isYouTube ? String(localized: "\(total) channels") : String(localized: "\(total) items"))
                : nil)
            Group {
                if Metrics.isPhone {
                    // The chips scroll sideways on a line of their own, with the filter field on the next one.
                    VStack(alignment: .leading, spacing: 12) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 10) {
                                chips
                            }
                            .padding(.horizontal, Metrics.pagePadding)
                        }
                        .scrollIndicators(.never)
                        .scrollClipDisabled()
                        .padding(.horizontal, -Metrics.pagePadding)
                        filterField(width: nil)
                    }
                } else {
                    HStack(spacing: 10) {
                        chips
                        Spacer()
                        filterField(width: 160)
                    }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        }
    }

    @ViewBuilder
    private var chips: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(LibrarySort.allCases.filter { isYouTube || $0 != .latestUpload }) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Order", selection: $descending) {
                Text("Ascending").tag(false)
                Text("Descending").tag(true)
            }
            .pickerStyle(.inline)
        } label: {
            FilterChip(title: sort.title, systemImage: "arrow.up.arrow.down", active: false)
        }
        .menuStyle(.button)
        .buttonStyle(.menuLabel)
        .menuIndicator(.hidden)
        .fixedSize()
        .onChange(of: sort) { _, value in
            descending = value.defaultDescending
        }

        Button {
            unwatchedOnly.toggle()
        } label: {
            FilterChip(title: String(localized: "Unwatched"), systemImage: "eye.slash", active: unwatchedOnly)
        }
        .buttonStyle(.appPlain)
        .fixedSize()

        Button {
            favoritesOnly.toggle()
        } label: {
            FilterChip(title: String(localized: "Favorites"), systemImage: "heart", active: favoritesOnly)
        }
        .buttonStyle(.appPlain)
        .fixedSize()

        if !genres.isEmpty {
            Menu {
                ForEach(genres, id: \.self) { genre in
                    Toggle(genre, isOn: Binding(
                        get: { selectedGenres.contains(genre) },
                        set: { on in
                            if on {
                                selectedGenres.insert(genre)
                            } else {
                                selectedGenres.remove(genre)
                            }
                        }
                    ))
                }
                if !selectedGenres.isEmpty {
                    Divider()
                    Button("Clear Genres") { selectedGenres = [] }
                }
            } label: {
                FilterChip(title: selectedGenres.isEmpty ? String(localized: "Genres") : String(localized: "\(selectedGenres.count) Genres"), systemImage: "theatermasks", active: !selectedGenres.isEmpty)
            }
            .menuStyle(.button)
            .buttonStyle(.menuLabel)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    /// A fixed width beside the chips, or the whole line when it has one of its own.
    private func filterField(width: CGFloat?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(palette.tertiaryText)
            PlainTextField("Filter", text: $filterText)
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil)
        }
        .padding(.horizontal, 12)
        .frame(height: Metrics.isTV ? 40 : 32)
        .filterFieldBackground()
    }

    // MARK: - Grid

    @ViewBuilder
    private var grid: some View {
        if isYouTube {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.compact(150, phone: 100), maximum: 180), spacing: Metrics.compact(20, phone: 12))], spacing: 28) {
                ForEach(items) { channel in
                    ChannelTile(channel: channel, size: Metrics.compact(128, phone: 88)) { app.open(channel) }
                        .id(channel.id)
                        .onAppear { loadMoreIfNeeded(channel) }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        } else if isFolderView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.compact(280, phone: 300), maximum: 360), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                ForEach(items) { item in
                    LandscapeCard(item: item, width: Metrics.compact(300, phone: 330)) {
                        if item.isPlayable {
                            app.play(item)
                        } else {
                            app.open(item)
                        }
                    }
                    .id(item.id)
                    .onAppear { loadMoreIfNeeded(item) }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.compact(170, phone: 145), maximum: 200), spacing: Metrics.compact(22, phone: 12), alignment: .top)], alignment: .leading, spacing: 26) {
                ForEach(items) { item in
                    PosterCard(item: item, width: Metrics.compact(170, phone: 145)) { app.open(item) }
                        .id(item.id)
                        .onAppear { loadMoreIfNeeded(item) }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.trailing, 24)
        }
    }

    // MARK: - Loading

    private static let pageSize = 150

    private func query(startIndex: Int, limit: Int) -> ItemQuery {
        var query = ItemQuery()
        query.parentId = library.id
        if isYouTube {
            query.includeItemTypes = [ItemType.series]
        } else if isFolderView {
            query.recursive = false
        } else {
            query.includeItemTypes = itemTypes
        }
        query.sortBy = sort.sortBy
        if sort == .name {
            query.fields.append("SortName")
        }
        query.sortOrder = Array(repeating: descending ? "Descending" : "Ascending", count: sort.sortBy.count)
        if unwatchedOnly {
            query.isPlayed = false
        }
        if favoritesOnly {
            query.isFavorite = true
        }
        query.genres = Array(selectedGenres)
        query.searchTerm = filterText.count >= 2 ? filterText : nil
        query.startIndex = startIndex
        query.limit = limit
        return query
    }

    private func load(reset: Bool) async {
        guard let client = app.client else {
            return
        }
        loading = true
        defer { loading = false }
        let start = reset ? 0 : items.count
        let key = queryKey
        // A refresh fetches as many items as were loaded, so the page keeps its length and scroll position.
        let limit = reset && key == loadedQueryKey ? max(items.count, Self.pageSize) : Self.pageSize
        guard let response = try? await client.items(query(startIndex: start, limit: limit)) else {
            loaded = true
            return
        }
        if reset {
            items = response.items
            loadedQueryKey = key
        } else {
            items += response.items
        }
        updateLetters()
        total = response.totalRecordCount ?? items.count
        loaded = true
    }

    private func loadMoreIfNeeded(_ item: BaseItem) {
        // Only the tail is searched, as this runs for every cell that scrolls into view. The next page is
        // requested about ten rows ahead, so fast scrolling doesn't run into the end of the list.
        guard !loading, items.count < total, items.suffix(60).contains(where: { $0.id == item.id }) else {
            return
        }
        Task { await load(reset: false) }
    }
}

struct FilterChip: View {
    var title: String
    var systemImage: String
    var active: Bool
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(active ? palette.onAccent : palette.text)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(active ? AnyShapeStyle(palette.accent) : AnyShapeStyle(.white.opacity(hovering ? 0.14 : 0.08)), in: Capsule())
            .contentShape(Capsule())
            .onHoverOrFocus { hovering = $0 }
    }
}

struct LetterIndex: View {
    var letters: [String]
    var onSelect: (String) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 1) {
            ForEach(letters, id: \.self) { letter in
                Button {
                    onSelect(letter)
                } label: {
                    Text(letter)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 18, height: 15)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.appPlain)
            }
        }
        .padding(.vertical, 8)
        .background(.black.opacity(0.25), in: Capsule())
    }
}
