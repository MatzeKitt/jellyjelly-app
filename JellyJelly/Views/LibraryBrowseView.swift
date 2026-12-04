import SwiftUI

/// The root of the More tab in the compact layout: search, favorites, downloads, the libraries, and settings.
struct LibraryBrowseView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageTitle(title: String(localized: "More"), subtitle: app.serverName)
                    .padding(.horizontal, -Metrics.pagePadding)

                group {
                    // The TV has a tab for search.
                    if !Metrics.isTV {
                        row(String(localized: "Search"), systemImage: "magnifyingglass", section: .search)
                    }
                    row(String(localized: "Favorites"), systemImage: "heart.fill", section: .favorites)
                    if PlaybackSupport.hasDownloads {
                        row(String(localized: "Downloads"), systemImage: "arrow.down.circle.fill", section: .downloads)
                    }
                }

                if !app.libraries.isEmpty || app.audiobookLibraries.count > 1 {
                    group("LIBRARIES") {
                        ForEach(app.libraries) { library in
                            row(library.displayName, systemImage: app.systemImage(for: library), section: .library(library.id))
                        }
                        // The first one has its own tab.
                        ForEach(app.audiobookLibraries.dropFirst()) { library in
                            row(library.displayName, systemImage: "books.vertical.fill", section: .audiobooks(library.id))
                        }
                    }
                }

                group {
                    row(String(localized: "Settings"), systemImage: "gearshape.fill", section: .settings)
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.never)
        .ignoresSafeArea(edges: .top)
        .pullToRefresh {
            await app.loadLibraries()
        }
    }

    private func group<Content: View>(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(palette.tertiaryText)
                    .padding(.leading, 6)
            }
            VStack(spacing: 0) {
                content()
            }
            // Keeps a focused row's highlight inside the group's corners.
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background(palette.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.06)))
        }
    }

    private func row(_ title: String, systemImage: String, section: SidebarSection) -> some View {
        Button {
            app.section = section
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 26)
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.groupRow)
    }
}

/// The sections of music as chips, since the compact layout has no sidebar to list them.
struct CompactMusicSections: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.isCompactLayout) private var isCompactLayout

    var body: some View {
        if isCompactLayout {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(MusicSection.allCases, id: \.self) { section in
                        let selected = app.section == .music(section)
                        Button {
                            app.section = .music(section)
                        } label: {
                            Label(section.title, systemImage: section.systemImage)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(selected ? palette.onAccent : palette.text)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(selected ? palette.accent : palette.surface.opacity(0.8), in: Capsule())
                        }
                        .buttonStyle(.appPlain)
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
            .scrollIndicators(.never)
        }
    }
}
