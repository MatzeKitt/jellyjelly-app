import SwiftUI

// MARK: - Hover effect

/// The tvOS-like focus lift: scale and an accent ring on hover, or on tvOS, on focus.
///
/// On tvOS, the button inside uses the `cardFace` style, which leaves the focus effect to this modifier.
struct HoverLift: ViewModifier {
    var cornerRadius: CGFloat = Metrics.cardCorner
    var scale: CGFloat = 1.035
    /// Stacking a second `onHover` on the same view starves one of them, so callers listen here instead.
    var onHover: ((Bool) -> Void)?
    @State private var hovering = false
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .overlay {
                // Only the hovered card carries the ring, instead of every card drawing an invisible one.
                if hovering {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.9), lineWidth: Metrics.isTV ? 3 : 2)
                }
            }
            // The TV is watched from the couch, so focus has to stand out more than a hover.
            .scaleEffect(hovering ? (Metrics.isTV ? 1 + (scale - 1) * 2.4 : scale) : 1)
            .shadow(color: .black.opacity(Metrics.isTV && hovering ? 0.55 : 0), radius: 18, y: 10)
            .animation(.spring(response: 0.28, dampingFraction: 0.8), value: hovering)
            .onHoverOrFocus { inside in
                hovering = inside
                onHover?(inside)
            }
            .zIndex(hovering ? 1 : 0)
    }
}

extension View {
    func hoverLift(cornerRadius: CGFloat = Metrics.cardCorner, scale: CGFloat = 1.035, onHover: ((Bool) -> Void)? = nil) -> some View {
        modifier(HoverLift(cornerRadius: cornerRadius, scale: scale, onHover: onHover))
    }
}

#if os(tvOS)
/// The button of a card's artwork. tvOS would lift a plain button inside the card's clipping,
/// so the card draws the focus effect with `hoverLift` instead.
struct CardFaceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == CardFaceButtonStyle {
    static var cardFace: CardFaceButtonStyle { CardFaceButtonStyle() }
}

/// A plain button on the TV. Instead of the system's light platter, which clashes with the app's colors, it lifts
/// a little and gets a faint highlight, or with `highlights` off, only lifts, like a round play button.
struct TVPlainButtonStyle: ButtonStyle {
    var highlights = true

    func makeBody(configuration: Configuration) -> some View {
        TVPlainButtonBody(configuration: configuration, highlights: highlights)
    }

    private struct TVPlainButtonBody: View {
        let configuration: Configuration
        let highlights: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .background {
                    if highlights {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(.white.opacity(isFocused ? 0.14 : 0))
                            .padding(-4)
                    }
                }
                // Wide buttons, like the rows of a list, lift less, so they stay inside their group.
                .visualEffect { content, proxy in
                    let lift = highlights ? min(0.04, 12 / max(proxy.size.width, 1)) : 0.12
                    return content.scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1 + lift : 1))
                }
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 10, y: 5)
                .animation(.spring(response: 0.2), value: isFocused)
        }
    }
}

extension ButtonStyle where Self == TVPlainButtonStyle {
    static var appPlain: TVPlainButtonStyle { TVPlainButtonStyle() }
    static var appLift: TVPlainButtonStyle { TVPlainButtonStyle(highlights: false) }
}

/// A row of a grouped list, like in More. It lights up within its group, instead of lifting out of it.
struct TVGroupRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TVGroupRowBody(configuration: configuration)
    }

    private struct TVGroupRowBody: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .background(.white.opacity(configuration.isPressed ? 0.18 : (isFocused ? 0.12 : 0)))
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

extension ButtonStyle where Self == TVGroupRowButtonStyle {
    static var groupRow: TVGroupRowButtonStyle { TVGroupRowButtonStyle() }
}

/// The label of a menu like a sort order, which tvOS would otherwise draw on a platter of its own size.
struct TVMenuLabelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TVMenuLabelBody(configuration: configuration)
    }

    private struct TVMenuLabelBody: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                // Only with focus: some labels, like the filter chips, draw a capsule of their own.
                .background(.white.opacity(isFocused ? 0.22 : 0), in: Capsule())
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.08 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 8, y: 4)
                .animation(.spring(response: 0.2), value: isFocused)
        }
    }
}

extension ButtonStyle where Self == TVMenuLabelButtonStyle {
    static var menuLabel: TVMenuLabelButtonStyle { TVMenuLabelButtonStyle() }
}

/// A row of a list that's a button on the TV, like a song. The row draws its own highlight; this lifts it a little.
struct TVRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TVRowButtonBody(configuration: configuration)
    }

    private struct TVRowButtonBody: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.98 : (isFocused ? 1.02 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 10, y: 4)
                .animation(.spring(response: 0.2), value: isFocused)
        }
    }
}
#else
extension PrimitiveButtonStyle where Self == PlainButtonStyle {
    /// The button of a card's artwork, whose hover effect comes from `hoverLift`.
    static var cardFace: PlainButtonStyle { .plain }

    /// The label of a menu like a sort order, drawn as it is.
    static var menuLabel: PlainButtonStyle { .plain }

    /// A plain button, which on the TV gets a focus effect in the app's colors.
    static var appPlain: PlainButtonStyle { .plain }

    /// A plain button with a shape of its own, like a round play button, which on the TV lifts with focus.
    static var appLift: PlainButtonStyle { .plain }

    /// A row of a grouped list, which on the TV lights up within its group.
    static var groupRow: PlainButtonStyle { .plain }
}
#endif

/// A button for the text under a card. On tvOS, the card's artwork is the one place to focus,
/// so the text is no button there; the context menu has what it does.
struct CardTextButton<Label: View>: View {
    var action: () -> Void
    @ViewBuilder var label: Label

    var body: some View {
        #if os(tvOS)
        label
        #else
        Button(action: action) {
            label
        }
        .buttonStyle(.appPlain)
        #endif
    }
}

// MARK: - Building blocks

struct ProgressStrip: View {
    var progress: Double
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.55))
                Rectangle().fill(palette.accent).frame(width: proxy.size.width * progress)
            }
        }
        .frame(height: 4)
    }
}

struct DurationBadge: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct WatchedBadge: View {
    /// Inactive renders the same checkmark muted, as the "mark as watched" affordance.
    var active = true
    @Environment(\.palette) private var palette

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(active ? palette.onAccent : .white)
            .frame(width: 22, height: 22)
            .background(Circle().fill((active ? AnyShapeStyle(palette.accent) : AnyShapeStyle(.black.opacity(0.72))).shadow(.drop(radius: 3))))
            .overlay(Circle().strokeBorder(.white.opacity(active ? 0 : 0.15), lineWidth: 1))
    }
}

/// The watched checkmark as a button: marks watched or unwatched on click.
struct WatchedToggle: View {
    var item: BaseItem

    @Environment(AppModel.self) private var app
    @State private var hovering = false

    var body: some View {
        #if os(tvOS)
        // A second place to focus on every card would be in the way; the context menu marks items as watched.
        if item.isPlayed {
            WatchedBadge()
        }
        #else
        Button {
            app.togglePlayed(item)
        } label: {
            WatchedBadge(active: item.isPlayed)
                .scaleEffect(hovering ? 1.15 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.appPlain)
        .onHoverOrFocus { hovering = $0 }
        .animation(.spring(response: 0.2), value: hovering)
        .help(helpText)
        #endif
    }

    private var helpText: String {
        if item.isPlayed {
            return String(localized: "Mark as Unwatched")
        }
        return item.isSeries || item.isSeason ? String(localized: "Mark All as Watched") : String(localized: "Mark as Watched")
    }
}

struct CountBadge: View {
    var count: Int
    @Environment(\.palette) private var palette

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 11, weight: .bold).monospacedDigit())
            .foregroundStyle(palette.onAccent)
            .padding(.horizontal, 7)
            .frame(minWidth: 22, minHeight: 22)
            .background(Capsule().fill(palette.accent.shadow(.drop(radius: 3))))
    }
}

struct InfoBadge: View {
    var text: String
    var prominent = false
    @Environment(\.palette) private var palette

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .tracking(0.3)
            .foregroundStyle(prominent ? palette.onAccent : .white.opacity(0.9))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                if prominent {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.accent)
                } else {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 1)
                }
            }
    }
}

struct ChannelAvatar: View {
    var url: URL?
    var name: String?
    var size: CGFloat = 36
    @Environment(\.palette) private var palette

    var body: some View {
        RemoteImage(url: url) {
            ZStack {
                palette.surface
                Text(String((name ?? "?").prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(palette.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 1))
    }
}

struct SectionHeader: View {
    var title: String
    var subtitle: String?
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(palette.text)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
        }
    }
}

// MARK: - Shelf

struct Shelf<Content: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: title, subtitle: subtitle)
                .padding(.horizontal, Metrics.pagePadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Metrics.shelfSpacing) {
                    content()
                }
                .padding(.horizontal, Metrics.pagePadding)
                .padding(.vertical, 12)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Cards

/// A YouTube-style video tile: thumbnail, channel avatar, title, channel, and age.
struct VideoCard: View {
    var item: BaseItem
    var showChannel = true
    var action: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                Button(action: action) {
                    ZStack(alignment: .bottomTrailing) {
                        Color.black
                        RemoteImage(url: app.client?.thumbURL(item, width: 720))
                        if let duration = item.duration {
                            DurationBadge(text: Format.time(duration))
                                .padding(8)
                                .padding(.bottom, item.progress == nil ? 0 : 4)
                        }
                        if let progress = item.progress {
                            ProgressStrip(progress: progress)
                        }
                        if item.isPlayed {
                            Color.black.opacity(0.35)
                        }
                        DownloadBadge(itemId: item.id)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.cardFace)
                if item.isPlayed || hovering {
                    WatchedToggle(item: item).padding(8)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardCorner, style: .continuous))
            .hoverLift { hovering = $0 }

            HStack(alignment: .top, spacing: 10) {
                if showChannel {
                    CardTextButton {
                        if let channel = app.channel(for: item) {
                            app.open(channel)
                        }
                    } label: {
                        ChannelAvatar(url: app.client?.avatarURL(item), name: item.seriesName, size: 34)
                    }
                }
                // The thumbnail plays the video, the title opens its details.
                CardTextButton {
                    app.open(item)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(metaLine)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
            }
        }
        .itemContextMenu(item)
    }

    private var metaLine: String {
        var parts: [String] = []
        if showChannel, let channel = item.seriesName {
            parts.append(channel)
        }
        if let age = Format.relativeDay(item.uploadDate) {
            parts.append(age)
        }
        return parts.joined(separator: " · ")
    }
}

/// A 16:9 card for Continue Watching, Next Up, and episode rows.
struct LandscapeCard: View {
    var item: BaseItem
    var width: CGFloat = 320
    var action: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Button(action: action) {
                    ZStack(alignment: .bottomLeading) {
                        Color.black
                        RemoteImage(url: app.client?.thumbURL(item, width: 640))
                        LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                        if let duration = item.duration {
                            let left = item.hasResumePosition ? max(0, duration - item.resumePosition) : duration
                            Text(item.hasResumePosition ? String(localized: "\(Format.duration(left)) left") : Format.duration(duration))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                .padding(10)
                                .padding(.bottom, item.progress == nil ? 0 : 4)
                        }
                        if let progress = item.progress {
                            ProgressStrip(progress: progress)
                        }
                        DownloadBadge(itemId: item.id)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.cardFace)
                if item.isPlayed || hovering {
                    WatchedToggle(item: item).padding(8)
                }
            }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardCorner, style: .continuous))
            .hoverLift { hovering = $0 }

            // A YouTube video's title opens its details, as on the video tiles.
            CardTextButton {
                if app.isYouTube(item) {
                    app.open(item)
                } else {
                    action()
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(primaryTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    if let secondaryTitle {
                        Text(secondaryTitle)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .itemContextMenu(item)
    }

    private var primaryTitle: String {
        if item.isEpisode, !app.isYouTube(item), let series = item.seriesName {
            return series
        }
        return item.displayName
    }

    private var secondaryTitle: String? {
        if item.isEpisode {
            if app.isYouTube(item) {
                return [item.seriesName, Format.relativeDay(item.uploadDate)].compactMap { $0 }.joined(separator: " · ")
            }
            return [item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · ")
        }
        return item.productionYear.map(String.init)
    }
}

/// A 2:3 poster for movies and shows.
struct PosterCard: View {
    var item: BaseItem
    var width: CGFloat = 180
    var action: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The watched toggle sits beside the poster button, not inside it, so its clicks don't open the item.
            ZStack(alignment: .topTrailing) {
                Button(action: action) {
                    ZStack {
                        RemoteImage(url: app.client?.posterURL(item, width: 400)) {
                            ZStack {
                                palette.surface
                                Text(item.displayName)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(palette.secondaryText)
                                    .multilineTextAlignment(.center)
                                    .padding()
                            }
                        }
                        if let progress = item.progress {
                            VStack {
                                Spacer()
                                ProgressStrip(progress: progress)
                            }
                        }
                        DownloadBadge(itemId: item.id)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.cardFace)
                if item.isPlayed || hovering {
                    WatchedToggle(item: item).padding(8)
                } else if item.isSeries, item.unplayedCount > 0 {
                    CountBadge(count: item.unplayedCount).padding(8)
                }
            }
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardCorner, style: .continuous))
            .hoverLift { hovering = $0 }

            CardTextButton(action: action) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    if let year = item.productionYear {
                        Text(String(year))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                .frame(width: width, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .itemContextMenu(item)
    }
}

/// A round channel tile with an unwatched counter.
struct ChannelTile: View {
    var channel: BaseItem
    var size: CGFloat = 96
    var isSelected = false
    var action: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    ChannelAvatar(url: app.client?.avatarURL(channel, width: Int(size * 2)), name: channel.name, size: size)
                        .overlay {
                            // On the TV, the ring of the selected channel turns white with focus, to tell the two apart.
                            Circle().strokeBorder(Metrics.isTV && isSelected && hovering ? .white : palette.accent,
                                                  lineWidth: isSelected || hovering ? 3 : 0)
                        }
                        .scaleEffect(hovering ? 1.06 : 1)
                    if channel.unplayedCount > 0 {
                        CountBadge(count: channel.unplayedCount)
                            .offset(x: 4, y: -2)
                    }
                }
                Text(channel.displayName)
                    .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? palette.accent : palette.secondaryText)
                    .lineLimit(1)
                    .frame(width: size + 16)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.cardFace)
        .onHoverOrFocus { hovering = $0 }
        .animation(.spring(response: 0.25), value: hovering)
        .itemContextMenu(channel)
    }
}

// MARK: - Buttons

struct AccentButtonStyle: ButtonStyle {
    var prominent = true
    /// How large the button is drawn, as a factor of its usual size.
    var size: CGFloat = 1
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        AccentButtonBody(configuration: configuration, prominent: prominent, size: size, palette: palette)
    }

    private struct AccentButtonBody: View {
        let configuration: Configuration
        let prominent: Bool
        let size: CGFloat
        let palette: Palette
        #if os(tvOS)
        @Environment(\.isFocused) private var hovering
        #else
        @State private var hovering = false
        #endif

        var body: some View {
            configuration.label
                .font(.system(size: 14 * size, weight: .semibold))
                .foregroundStyle(foreground)
                .padding(.horizontal, 20 * size)
                .padding(.vertical, 11 * size)
                .background {
                    Capsule().fill(background)
                }
                .overlay {
                    Capsule().strokeBorder(.white.opacity(prominent || (Metrics.isTV && hovering) ? 0 : 0.12), lineWidth: 1)
                }
                .brightness(prominent && hovering ? 0.08 : 0)
                .scaleEffect(configuration.isPressed ? 0.96 : (hovering ? (Metrics.isTV ? 1.08 : 1.03) : 1))
                .shadow(color: .black.opacity(Metrics.isTV && hovering ? 0.45 : 0), radius: 12, y: 6)
                .animation(.spring(response: 0.2), value: hovering)
                #if !os(tvOS)
                .onHoverOrFocus { hovering = $0 }
                #endif
        }

        private var foreground: Color {
            if prominent {
                return palette.onAccent
            }
            // A focused button on the TV turns white, like the system's.
            return Metrics.isTV && hovering ? .black : .white
        }

        private var background: AnyShapeStyle {
            if prominent {
                return AnyShapeStyle(palette.accent)
            }
            if Metrics.isTV && hovering {
                return AnyShapeStyle(.white)
            }
            return AnyShapeStyle(.white.opacity(hovering ? 0.22 : 0.14))
        }
    }
}

struct CircleIconButtonStyle: ButtonStyle {
    var size: CGFloat = 42
    var active = false
    /// Whether the button grows into a capsule when its label is wider than the circle, like a download with its speed.
    var expands = false
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        CircleIconButtonBody(configuration: configuration, size: size, active: active, expands: expands, palette: palette)
    }

    private struct CircleIconButtonBody: View {
        let configuration: Configuration
        let size: CGFloat
        let active: Bool
        let expands: Bool
        let palette: Palette
        /// Only the TV shows focus on these buttons; the Mac and iPad have the pointer.
        @Environment(\.isFocused) private var isFocused
        private var focused: Bool { Metrics.isTV && isFocused }

        var body: some View {
            configuration.label
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(focused ? (active ? palette.accentDeep : .black) : (active ? palette.accent : .white))
                .frame(minWidth: size, maxWidth: expands ? nil : size, minHeight: size, maxHeight: size)
                .fixedSize(horizontal: expands, vertical: false)
                .background(focused ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(configuration.isPressed ? 0.25 : 0.14)), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(focused ? 0 : 0.12), lineWidth: 1))
                .contentShape(Capsule())
                .scaleEffect(focused ? 1.15 : 1)
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 10, y: 5)
                .animation(.spring(response: 0.2), value: focused)
        }
    }
}

// MARK: - States

struct LoadingView: View {
    @Environment(\.palette) private var palette

    var body: some View {
        ProgressView()
            .controlSize(.large)
            .tint(palette.accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyStateView: View {
    var systemImage: String
    var title: String
    var message: String?
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(palette.accent)
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(palette.text)
            if let message {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
