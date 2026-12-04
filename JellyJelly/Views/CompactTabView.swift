#if os(iOS) || os(tvOS)
import SwiftUI

/// The layout for narrow screens like the iPhone's: a tab bar instead of the sidebar, and the music player
/// as the tab bar's accessory. Everything without a tab of its own lives in the More tab.
///
/// The tab bar keeps to five tabs, since iOS would otherwise move the last ones into a list of its own.
///
/// The Apple TV uses it too, with the tab bar at the top of the screen. There, search gets a tab of its own,
/// and Now Playing one while music or an audiobook is loaded, as the TV has no room for a player bar.
struct CompactTabView: View {
    enum MainTab: Hashable {
        case home
        case subscriptions
        case search
        case music
        case audiobooks
        case nowPlaying
        case more
    }

    @Environment(AppModel.self) private var app
    /// Where each tab was, to return there when switching back to it.
    @State private var places: [MainTab: NavigationPlace] = [:]

    var body: some View {
        TabView(selection: selection) {
            Tab("Home", systemImage: "house.fill", value: MainTab.home) {
                page(.home)
            }
            if app.hasYouTube {
                Tab("Subscriptions", systemImage: "play.rectangle.on.rectangle.fill", value: MainTab.subscriptions) {
                    page(.subscriptions)
                }
            }
            #if os(tvOS)
            Tab("Search", systemImage: "magnifyingglass", value: MainTab.search) {
                page(.search)
            }
            #endif
            if app.hasMusic {
                Tab("Music", systemImage: "music.note", value: MainTab.music) {
                    page(.music)
                }
            }
            if app.hasAudiobooks {
                Tab("Audiobooks", systemImage: "books.vertical.fill", value: MainTab.audiobooks) {
                    page(.audiobooks)
                }
            }
            #if os(tvOS)
            if app.music.current != nil {
                Tab("Now Playing", systemImage: "waveform", value: MainTab.nowPlaying) {
                    NowPlayingView()
                        .tvCanvas(belowTabBar: true)
                }
            }
            #endif
            Tab("More", systemImage: "ellipsis", value: MainTab.more) {
                page(.more)
            }
        }
        #if os(iOS)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: app.music.current != nil) {
            NowPlayingAccessory()
        }
        #endif
        .environment(\.isCompactLayout, true)
        .onChange(of: currentPlace) { _, place in
            places[tab(for: place.section)] = place
        }
    }

    private var currentPlace: NavigationPlace {
        NavigationPlace(section: app.section, path: app.path)
    }

    /// Switching tabs returns to where that tab was; tapping the selected tab again goes back to its first page.
    private var selection: Binding<MainTab> {
        Binding {
            // On the iPhone, Now Playing covers the tabs instead.
            Metrics.isTV && app.showsNowPlaying && app.music.current != nil ? .nowPlaying : tab(for: app.section)
        } set: { tab in
            if tab == .nowPlaying {
                app.showsNowPlaying = true
                return
            }
            if Metrics.isTV, app.showsNowPlaying {
                app.showsNowPlaying = false
                // Leaving Now Playing for the tab that was selected before keeps its page.
                if tab == self.tab(for: app.section) {
                    return
                }
            }
            // The tab being left keeps its pages, showing this place while another tab is selected.
            places[self.tab(for: app.section)] = currentPlace
            let place = tab == self.tab(for: app.section) ? nil : places[tab]
            app.section = place?.section ?? root(of: tab)
            app.path = place?.path ?? []
        }
    }

    private func root(of tab: MainTab) -> SidebarSection {
        switch tab {
        case .home: .home
        case .subscriptions: .subscriptions
        case .search: .search
        case .music: .music(.listenNow)
        case .audiobooks: app.audiobookLibraries.first.map { .audiobooks($0.id) } ?? .browse
        case .more, .nowPlaying: .browse
        }
    }

    /// The selected tab follows the app's navigation. Every other tab that was opened before keeps its pages
    /// alive at the place it was left, so switching back shows them at once, without loading them again.
    @ViewBuilder
    private func page(_ tab: MainTab) -> some View {
        let isSelected = self.tab(for: app.section) == tab
        // One branch for both cases, so the stack keeps its identity when the tab is selected again.
        if isSelected || places[tab] != nil {
            ContentStack(place: isSelected ? nil : places[tab])
                #if os(tvOS)
                .tvCanvas(belowTabBar: true)
                #else
                // Pages reach under the status bar and keep clear of it themselves, like in the sidebar layout.
                .ignoresSafeArea(edges: .top)
                #endif
        } else {
            Color.clear
        }
    }

    private func tab(for section: SidebarSection) -> MainTab {
        switch section {
        case .home: .home
        case .subscriptions: app.hasYouTube ? .subscriptions : .more
        case .search: Metrics.isTV ? .search : .more
        case .music: app.hasMusic ? .music : .more
        case let .audiobooks(id): id == app.audiobookLibraries.first?.id ? .audiobooks : .more
        case .favorites, .downloads, .library, .settings, .browse: .more
        }
    }
}

#if os(iOS)
/// The song or audiobook that's playing, in the tab bar. Tapping it opens Now Playing.
private struct NowPlayingAccessory: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        let music = app.music
        if let item = music.current {
            HStack(spacing: 10) {
                CoverArt(url: music.coverURL(app: app, width: 120), cornerRadius: 6, systemImage: music.book == nil ? "music.note" : "book.closed.fill")
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(music.book?.title ?? item.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if placement != .inline, let line = music.book.flatMap({ $0.chapters.count > 1 ? music.currentChapter?.title : $0.author }) ?? item.artistLine {
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    music.togglePlayPause()
                } label: {
                    Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.appPlain)
                .accessibilityLabel(music.isPlaying ? "Pause" : "Play")
                if placement != .inline {
                    if music.book != nil {
                        Button {
                            music.skip(by: app.settings.audiobookSkipForward)
                        } label: {
                            Image(systemName: AppSettings.skipSymbol(app.settings.audiobookSkipForward, forward: true))
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.appPlain)
                        .accessibilityLabel("Forward \(Int(app.settings.audiobookSkipForward)) Seconds")
                    } else {
                        Button {
                            music.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.appPlain)
                        .disabled(!music.hasNext)
                        .accessibilityLabel("Next")
                    }
                }
            }
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .onTapGesture {
                app.showsNowPlaying = true
            }
        }
    }
}
#endif
#endif
