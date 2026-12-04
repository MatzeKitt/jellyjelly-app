import SwiftUI

/// The six color schemes, mirroring JellyGoose's appearance options.
enum ThemeScheme: String, CaseIterable, Identifiable, Codable {
    case violetSignal
    case ember
    case evergreen
    case blueHour
    case roseNoir
    case trueBlack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .violetSignal: String(localized: "Violet Signal")
        case .ember: String(localized: "Ember")
        case .evergreen: String(localized: "Evergreen")
        case .blueHour: String(localized: "Blue Hour")
        case .roseNoir: String(localized: "Rose Noir")
        case .trueBlack: String(localized: "True Black")
        }
    }

    var palette: Palette {
        switch self {
        case .violetSignal:
            Palette(accent: Color(hex: 0xA78BFA), accentDeep: Color(hex: 0x7C3AED),
                    backgroundTop: Color(hex: 0x1A1033), backgroundBottom: Color(hex: 0x0B0814),
                    sidebar: Color(hex: 0x120C22), surface: Color(hex: 0x231840))
        case .ember:
            Palette(accent: Color(hex: 0xFB923C), accentDeep: Color(hex: 0xEA580C),
                    backgroundTop: Color(hex: 0x2A140A), backgroundBottom: Color(hex: 0x100906),
                    sidebar: Color(hex: 0x1C0F08), surface: Color(hex: 0x33190D))
        case .evergreen:
            Palette(accent: Color(hex: 0x34D399), accentDeep: Color(hex: 0x059669),
                    backgroundTop: Color(hex: 0x0C2219), backgroundBottom: Color(hex: 0x050E0A),
                    sidebar: Color(hex: 0x081711), surface: Color(hex: 0x123024))
        case .blueHour:
            Palette(accent: Color(hex: 0x60A5FA), accentDeep: Color(hex: 0x2563EB),
                    backgroundTop: Color(hex: 0x0F1D38), backgroundBottom: Color(hex: 0x060B16),
                    sidebar: Color(hex: 0x0A1428), surface: Color(hex: 0x15274A))
        case .roseNoir:
            Palette(accent: Color(hex: 0xFB7185), accentDeep: Color(hex: 0xE11D48),
                    backgroundTop: Color(hex: 0x2A0F18), backgroundBottom: Color(hex: 0x0F0609),
                    sidebar: Color(hex: 0x1C0A10), surface: Color(hex: 0x36141F))
        case .trueBlack:
            Palette(accent: Color(hex: 0xF5F5F5), accentDeep: Color(hex: 0xA3A3A3),
                    backgroundTop: .black, backgroundBottom: .black,
                    sidebar: Color(hex: 0x0A0A0A), surface: Color(hex: 0x1A1A1A))
        }
    }
}

struct Palette: Equatable {
    var accent: Color
    var accentDeep: Color
    var backgroundTop: Color
    var backgroundBottom: Color
    var sidebar: Color
    var surface: Color

    var text: Color { .white }
    var secondaryText: Color { .white.opacity(0.68) }
    var tertiaryText: Color { .white.opacity(0.45) }
    var hairline: Color { .white.opacity(0.08) }

    /// Text drawn on top of the accent color.
    var onAccent: Color { accent == Color(hex: 0xF5F5F5) ? .black : .white }

    var backgroundGradient: LinearGradient {
        LinearGradient(colors: [backgroundTop, backgroundBottom], startPoint: .top, endPoint: .bottom)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = ThemeScheme.violetSignal.palette
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

@MainActor
enum Metrics {
    /// The side margin of pages; narrower on the iPhone's small screen, and on the TV, as wide as the
    /// margin TVs may cut off.
    static var pagePadding: CGFloat { isPhone ? 18 : (isTV ? 54 : 40) }
    nonisolated static let cardCorner: CGFloat = 12
    static var shelfSpacing: CGFloat { isPhone ? 12 : 18 }
    /// How far the Mac's hidden title bar reaches into a page, which fixed top paddings of pages include.
    nonisolated static let titleBarHeight: CGFloat = 34

    static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    nonisolated static var isTV: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    /// How much larger the TV draws the layout made for the Mac, so it reads from the couch: its 1920 × 1080
    /// points hold a page laid out like a Mac window of 1280 × 720.
    nonisolated static let tvScale: CGFloat = 1.5

    /// Scales a width designed for the Mac down for the iPhone.
    static func compact(_ width: CGFloat, phone: CGFloat) -> CGFloat {
        isPhone ? phone : width
    }
}

extension EnvironmentValues {
    /// The height of the status bar area on iOS, which pages reaching to the top of the screen keep free. Zero on the Mac.
    @Entry var topSafeArea: CGFloat = 0
    /// Whether the app shows its tab-based layout for narrow screens, like the iPhone's.
    @Entry var isCompactLayout = false
}

private struct PageTopPadding: ViewModifier {
    var macPadding: CGFloat
    @Environment(\.topSafeArea) private var topSafeArea

    func body(content: Content) -> some View {
        #if os(macOS)
        content.padding(.top, macPadding)
        #else
        content.padding(.top, topSafeArea + max(8, macPadding - Metrics.titleBarHeight))
        #endif
    }
}

extension View {
    /// The top padding of a page that reaches under the Mac's hidden title bar,
    /// which on iOS keeps the content clear of the status bar instead.
    func pageTopPadding(_ macPadding: CGFloat) -> some View {
        modifier(PageTopPadding(macPadding: macPadding))
    }
}

/// A row of buttons and filters under a page header. The iPhone scrolls it sideways instead of squeezing it.
struct ControlRow<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        if Metrics.isPhone {
            ScrollView(.horizontal) {
                HStack(spacing: spacing) {
                    content
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
        } else {
            HStack(spacing: spacing) {
                content
            }
            .padding(.horizontal, Metrics.pagePadding)
        }
    }
}

extension View {
    /// Reloads a page from the server when it's pulled down and let go. Unlike `refreshable`, its spinner shows
    /// below the status bar, where pages reaching under it would otherwise hide it behind the Dynamic Island.
    /// Apply it to the page's vertical scroll view or list.
    func pullToRefresh(_ action: @escaping () async -> Void) -> some View {
        #if os(iOS)
        modifier(PullToRefresh(action: action))
        #else
        self
        #endif
    }
}

#if os(iOS)
struct PullToRefresh: ViewModifier {
    var action: () async -> Void

    @Environment(\.topSafeArea) private var topSafeArea
    @Environment(\.palette) private var palette
    /// How far the page is pulled down past its top.
    @State private var pull: CGFloat = 0
    @State private var isDragging = false
    /// Whether letting go now refreshes.
    @State private var isArmed = false
    @State private var isRefreshing = false

    private let threshold: CGFloat = 90

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                -(geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, value in
                pull = max(0, value)
                if isDragging, !isRefreshing {
                    isArmed = pull >= threshold
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    isDragging = true
                } else if isDragging {
                    isDragging = false
                    if isArmed {
                        isArmed = false
                        refresh()
                    }
                }
            }
            .overlay(alignment: .top) {
                indicator
            }
            .sensoryFeedback(.impact(weight: .light), trigger: isArmed) { _, armed in armed }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .debugPullToRefresh)) { _ in
                refresh()
            }
            #endif
    }

    private func refresh() {
        guard !isRefreshing else {
            return
        }
        isRefreshing = true
        Task {
            await action()
            withAnimation(.easeOut(duration: 0.2)) {
                isRefreshing = false
            }
        }
    }

    @ViewBuilder
    private var indicator: some View {
        let progress = min(1, pull / threshold)
        if isRefreshing || (isDragging && pull > 4) {
            ZStack {
                if isRefreshing {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(palette.text)
                } else {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(isArmed ? palette.accent : palette.text)
                        .rotationEffect(.degrees(isArmed ? 180 : 0))
                        .animation(.easeOut(duration: 0.15), value: isArmed)
                }
            }
            .frame(width: 38, height: 38)
            .background(.ultraThinMaterial, in: Circle())
            .opacity(isRefreshing ? 1 : progress)
            .scaleEffect(isRefreshing ? 1 : 0.6 + 0.4 * progress)
            .padding(.top, topSafeArea + 8)
            .transition(.opacity.combined(with: .scale(scale: 0.6)))
            .allowsHitTesting(false)
        }
    }
}

#if DEBUG
extension Notification.Name {
    /// Starts the pull-to-refresh of every page, for checking where its spinner shows.
    static let debugPullToRefresh = Notification.Name("debugPullToRefresh")
}
#endif
#endif

/// The buttons of an item page: playback first, then what to do with the item, like favoriting,
/// downloading, or marking it as played. The iPhone gives each group a line of its own.
struct ActionRows<Primary: View, Secondary: View>: View {
    var spacing: CGFloat = 12
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary

    var body: some View {
        if Metrics.isPhone {
            VStack(alignment: alignment, spacing: spacing) {
                line(primary)
                line(secondary)
            }
        } else {
            HStack(spacing: spacing) {
                primary
                secondary
            }
        }
    }

    /// A line that scrolls sideways when it's still too long for the screen, reaching to its edges.
    private func line(_ content: some View) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) {
                content
            }
            ScrollView(.horizontal) {
                HStack(spacing: spacing) {
                    content
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
            .padding(.horizontal, -Metrics.pagePadding)
        }
    }
}
