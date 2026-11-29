#if os(iOS)
import SwiftUI

/// The layout for narrow screens like the iPhone's: a tab bar instead of the sidebar, and the music player
/// as the tab bar's accessory. Everything without a tab of its own lives in the More tab.
///
/// The tab bar keeps to five tabs, since iOS would otherwise move the last ones into a list of its own.
struct CompactTabView: View {
    enum PhoneTab: Hashable {
        case home
        case subscriptions
        case music
        case audiobooks
        case more
    }

    @Environment(AppModel.self) private var app
    /// Where each tab was, to return there when switching back to it.
    @State private var places: [PhoneTab: NavigationPlace] = [:]

    var body: some View {
        TabView(selection: selection) {
            Tab("Home", systemImage: "house.fill", value: PhoneTab.home) {
                page(.home)
            }
            if app.hasYouTube {
                Tab("Subscriptions", systemImage: "play.rectangle.on.rectangle.fill", value: PhoneTab.subscriptions) {
                    page(.subscriptions)
                }
            }
            if app.hasMusic {
                Tab("Music", systemImage: "music.note", value: PhoneTab.music) {
                    page(.music)
                }
            }
            if app.hasAudiobooks {
                Tab("Audiobooks", systemImage: "books.vertical.fill", value: PhoneTab.audiobooks) {
                    page(.audiobooks)
                }
            }
            Tab("More", systemImage: "ellipsis", value: PhoneTab.more) {
                page(.more)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: app.music.current != nil) {
            NowPlayingAccessory()
        }
        .environment(\.isCompactLayout, true)
        .onChange(of: currentPlace) { _, place in
            places[tab(for: place.section)] = place
        }
    }

    private var currentPlace: NavigationPlace {
        NavigationPlace(section: app.section, path: app.path)
    }

    /// Switching tabs returns to where that tab was; tapping the selected tab again goes back to its first page.
    private var selection: Binding<PhoneTab> {
        Binding {
            tab(for: app.section)
        } set: { tab in
            // The tab being left keeps its pages, showing this place while another tab is selected.
            places[self.tab(for: app.section)] = currentPlace
            let place = tab == self.tab(for: app.section) ? nil : places[tab]
            app.section = place?.section ?? root(of: tab)
            app.path = place?.path ?? []
        }
    }

    private func root(of tab: PhoneTab) -> SidebarSection {
        switch tab {
        case .home: .home
        case .subscriptions: .subscriptions
        case .music: .music(.listenNow)
        case .audiobooks: app.audiobookLibraries.first.map { .audiobooks($0.id) } ?? .browse
        case .more: .browse
        }
    }

    /// The selected tab follows the app's navigation. Every other tab that was opened before keeps its pages
    /// alive at the place it was left, so switching back shows them at once, without loading them again.
    @ViewBuilder
    private func page(_ tab: PhoneTab) -> some View {
        let isSelected = self.tab(for: app.section) == tab
        // One branch for both cases, so the stack keeps its identity when the tab is selected again.
        if isSelected || places[tab] != nil {
            ContentStack(place: isSelected ? nil : places[tab])
                // Pages reach under the status bar and keep clear of it themselves, like in the sidebar layout.
                .ignoresSafeArea(edges: .top)
        } else {
            Color.clear
        }
    }

    private func tab(for section: SidebarSection) -> PhoneTab {
        switch section {
        case .home: .home
        case .subscriptions: app.hasYouTube ? .subscriptions : .more
        case .music: app.hasMusic ? .music : .more
        case let .audiobooks(id): id == app.audiobookLibraries.first?.id ? .audiobooks : .more
        case .search, .favorites, .downloads, .library, .settings, .browse: .more
        }
    }
}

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
                .buttonStyle(.plain)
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
                        .buttonStyle(.plain)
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
                        .buttonStyle(.plain)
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
