import SwiftUI

struct PlayerView: View {
    var model: PlayerModel

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    /// Which overlay has the remote's focus on the TV.
    @FocusState private var overlayFocus: OverlayFocus?
    #if os(iOS)
    @FocusState private var keyboardFocus: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The whole screen, safe area included, and its safe area, which place the video and the mini player.
    @State private var screen: CGSize = .zero
    @State private var safeArea = EdgeInsets()
    /// The video is being swiped down to shrink it into the mini player.
    @State private var isDraggingVideo = false
    @State private var dragOffset: CGSize = .zero
    /// How far the swipe down has faded out the background, from 0 to 1.
    @State private var fadeProgress: CGFloat = 0
    /// Where the video keeps to the finger once the finger has reached it; until then the video lags behind.
    @State private var grabOffset: CGSize?
    /// How far the mini player has been dragged.
    @State private var miniOffset: CGSize = .zero
    #elseif os(tvOS)
    /// Whether the controls' timeline has the focus, where the left and right of the remote move through the video.
    @State private var isTimelineFocused = false
    #endif

    var body: some View {
        ZStack {
            #if os(iOS)
            touchVideo

            // Outside the overlays, which fade out while the video is swiped down, so the swipe keeps going.
            TouchGestureLayer(model: model)
                .simultaneousGesture(swipeDownGesture)
                .allowsHitTesting(!model.isMiniPlayer)
            #else
            Color.black.ignoresSafeArea()

            // In picture in picture, the floating window owns the video view.
            VideoSurface(engineView: model.isPictureInPicture ? nil : model.engine?.videoView)
                .ignoresSafeArea()
            #endif

            overlays
                #if os(tvOS)
                // Unlike the pages, the TV draws the controls at their own size: scaled up over the video, they blur.
                // Text without a font of its own reads at the Mac's size, as on the pages.
                .font(.system(size: 13))
                // Keeps the overlays off the screen's edges, which the player otherwise reaches; backgrounds still fill the screen.
                .safeAreaPadding(EdgeInsets(top: 30, leading: 40, bottom: 30, trailing: 40))
                #elseif os(iOS)
                // While the video is dragged or in the mini player, only the video shows.
                .opacity(overlayOpacity)
                .allowsHitTesting(!model.isMiniPlayer)
                #endif

            #if os(iOS)
            if model.isMiniPlayer {
                miniPlayerTouchArea
            }
            #endif
        }
        #if !os(tvOS)
        .onContinuousHover { phase in
            if case .active = phase {
                model.userActivity()
            }
        }
        #endif
        .animation(.easeInOut(duration: 0.2), value: model.showStats)
        .preferredColorScheme(colorScheme)
        #if os(macOS)
        .onAppear {
            // A text field left focused behind the player would swallow the playback keys.
            NSApp.mainWindow?.makeFirstResponder(nil)
        }
        #elseif os(tvOS)
        .onPlayPauseCommand {
            model.togglePause()
            model.userActivity()
        }
        .background {
            // Menu first cancels looking for another place in the video, then hides the controls, then closes the player.
            MenuPressHandler {
                if model.scrub != nil {
                    model.cancelScrub()
                } else if model.controlsVisible, !model.isPaused, model.phase == .playing {
                    model.hideControls()
                } else {
                    model.close()
                }
            }
            TVRemoteInput(takesEdgeClicks: takesEdgeClicks, takesArrows: takesArrows, onEvent: handle)
        }
        #else
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
        .onGeometryChange(for: CGSize.self) { proxy in
            let insets = proxy.safeAreaInsets
            return CGSize(
                width: proxy.size.width + insets.leading + insets.trailing,
                height: proxy.size.height + insets.top + insets.bottom
            )
        } action: { screen = $0 }
        // Moving into the mini player and back, also with the picture in picture button.
        .animation(.spring(duration: 0.35), value: model.isMiniPlayer)
        .statusBarHidden(!model.isMiniPlayer)
        .persistentSystemOverlays(model.isMiniPlayer || model.controlsVisible ? .automatic : .hidden)
        // Shortcuts from a hardware keyboard, like on the Mac, but not while browsing next to the mini player.
        .focusable(!model.isMiniPlayer)
        .focusEffectDisabled()
        .focused($keyboardFocus)
        .onKeyPress(phases: .down) { press in
            handle(press) ? .handled : .ignored
        }
        .onAppear {
            keyboardFocus = true
        }
        .onChange(of: model.isMiniPlayer) { _, isMiniPlayer in
            keyboardFocus = !isMiniPlayer
        }
        #endif
    }

    @ViewBuilder
    private var overlays: some View {
        ZStack {
            #if os(macOS)
            // Gesture layer: click to pause, double-click for full screen. The click doesn't wait to rule out a double-click,
            // so a double-click pauses and plays again on the way.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture(count: 1) { model.togglePause() }
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.toggleFullScreen() })
            #elseif os(tvOS)
            // Takes the remote while the controls are hidden.
            if !model.controlsVisible {
                TVRemoteLayer(model: model, focusOverlay: focusOverlay)
                    .focused($overlayFocus, equals: .remote)
                    // Filling the screen, it would otherwise take the focus from Up Next when moving on to Cancel.
                    .disabled(isUpNextFocused)
            }
            #endif

            if let text = model.subtitleText {
                SubtitleOverlay(text: text, scale: app.settings.subtitleScale, raised: model.controlsVisible)
                    .allowsHitTesting(false)
            }

            if model.showsBufferingIndicator, !model.phase.isFailed {
                BufferingIndicator(progress: model.bufferProgress, loading: model.phase == .loading)
                    .allowsHitTesting(false)
            }

            #if os(macOS) || os(tvOS)
            // The touch controls show play and pause in the middle themselves.
            if let flash = model.playPauseFlash {
                PlayPauseFlashView(isPaused: flash.isPaused)
                    .id(flash.id)
                    // Shows right away, also while the controls fade in.
                    .transition(.identity)
                    .allowsHitTesting(false)
            }
            #endif

            if case let .failed(message) = model.phase {
                PlayerErrorView(message: message, transcodingAllowed: app.settings.transcodingEnabled) {
                    model.close()
                }
            }

            #if os(macOS)
            PlayerChrome(model: model)
                .opacity(model.controlsVisible ? 1 : 0)
                .allowsHitTesting(model.controlsVisible)
                .animation(.easeInOut(duration: 0.25), value: model.controlsVisible)
            #elseif os(tvOS)
            // Hidden controls leave the hierarchy, so the focus can't stay on one of them.
            if model.controlsVisible {
                TVPlayerChrome(model: model, isTimelineFocused: $isTimelineFocused, overlayFocused: isOverlayFocused)
                    .transition(.opacity)
            }
            #else
            TouchPlayerChrome(model: model)
                .opacity(model.controlsVisible ? 1 : 0)
                .allowsHitTesting(model.controlsVisible)
                .animation(.easeInOut(duration: 0.25), value: model.controlsVisible)
            #endif

            if model.showStats {
                StatsOverlay(model: model)
                    .padding(.top, Self.statsTop)
                    .padding(.bottom, Self.statsBottom)
                    .padding(.horizontal, isCompact ? 16 : Self.statsInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            VStack(alignment: .trailing, spacing: 14) {
                Spacer()
                if let segment = model.activeSegment {
                    SkipSegmentButton(segment: segment) {
                        model.skipActiveSegment()
                    }
                    .focused($overlayFocus, equals: .skip)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
                if let next = model.upNext {
                    UpNextCard(item: next, remaining: model.remaining, compact: isCompact, focus: $overlayFocus) {
                        model.playNext()
                    } onCancel: {
                        model.dismissUpNext()
                    }
                    #if os(tvOS)
                    .onAppear {
                        // Ready to play what's next with a click, unless a menu of the controls is open.
                        if !model.isInteractingWithControls {
                            overlayFocus = .playNext
                        }
                    }
                    #endif
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            #if os(tvOS)
            .onMoveCommand { direction in
                // Down leaves the overlays for the controls, at the timeline. With the controls showing, the focus
                // moves on to the timeline by itself. From the skip button, down first reaches Up Next below it.
                guard direction == .down, isOverlayFocused, !model.controlsVisible,
                      overlayFocus != .skip || model.upNext == nil
                else {
                    return
                }
                DispatchQueue.main.async {
                    // Let go of the overlay first, so the controls take the focus as they show.
                    overlayFocus = nil
                    model.userActivity()
                }
            }
            #endif
            .padding(.horizontal, isCompact ? 16 : Self.cornerInset)
            .padding(.bottom, model.controlsVisible ? Self.bottomControlsHeight : Self.cornerInset + 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .animation(.spring(response: 0.35), value: model.activeSegment?.id)
            .animation(.spring(response: 0.35), value: model.upNext?.id)
            .animation(.easeInOut(duration: 0.25), value: model.controlsVisible)
        }
        .animation(.easeInOut(duration: 0.25), value: model.controlsVisible)
    }

    /// Whether the skip button or Up Next has the focus.
    private var isOverlayFocused: Bool {
        overlayFocus != nil && overlayFocus != .remote
    }

    /// Whether Up Next shows and one of its buttons has the focus.
    private var isUpNextFocused: Bool {
        model.upNext != nil && (overlayFocus == .playNext || overlayFocus == .cancelNext)
    }

    /// Moves the focus to Up Next or the skip button, while one shows.
    private var focusOverlay: (() -> Void)? {
        if model.upNext != nil {
            return { overlayFocus = .playNext }
        }
        if model.activeSegment != nil {
            return { overlayFocus = .skip }
        }
        return nil
    }

    #if os(tvOS)
    /// Whether the remote's presses belong to the player, rather than to Up Next, the skip button, an open menu or an error.
    /// Those take every click, so swiping to Up Next's Cancel and clicking right there cancels.
    private var takesRemote: Bool {
        !isOverlayFocused && !model.isInteractingWithControls && !model.phase.isFailed
    }

    /// Swiping along the timeline often ends on the left or right, where the click then plays from the new place.
    private var takesEdgeClicks: Bool {
        takesRemote && (model.scrub == nil || model.scrub?.scan != nil)
    }

    /// Between the buttons, the click ring and arrow buttons move the focus.
    private var takesArrows: Bool {
        takesRemote && (!model.controlsVisible || isTimelineFocused)
    }

    private func handle(_ event: TVRemoteEvent) {
        switch event {
        case let .click(forward):
            model.remoteClicked(forward: forward)
        case let .hold(forward):
            model.remoteHeld(forward: forward)
        case let .tap(forward):
            if forward, !model.controlsVisible, let focusOverlay {
                focusOverlay()
            } else {
                model.userActivity()
            }
        case .rest:
            if takesRemote {
                model.userActivity()
            }
        case .activity:
            // The controls stay while the remote is in use.
            if model.controlsVisible {
                model.userActivity()
            }
        case let .swipe(distance, speed):
            if takesRemote, isTimelineFocused {
                model.scrub(bySwiping: distance, speed: speed)
            }
        case let .circle(turns):
            if takesRemote, isTimelineFocused {
                model.scrub(byCircling: turns)
            }
        }
    }
    #endif

    /// The player is dark, except that the mini player leaves the app's pages as they are.
    private var colorScheme: ColorScheme? {
        #if os(iOS)
        model.isMiniPlayer ? nil : .dark
        #else
        .dark
        #endif
    }

    /// Whether the screen is too small for the overlays at their full size, like the iPhone's in either orientation.
    private var isCompact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact || verticalSizeClass == .compact
        #else
        false
        #endif
    }

    /// How far the overlays at the bottom keep above the screen's edge to stay clear of the visible controls.
    /// On the TV, the overlays already keep within the safe area, like the controls.
    private static var bottomControlsHeight: CGFloat {
        #if os(iOS)
        84
        #elseif os(tvOS)
        100
        #else
        140
        #endif
    }

    /// How far the skip button and Up Next keep from the screen's side, and from its bottom with the controls hidden.
    private static var cornerInset: CGFloat {
        #if os(tvOS)
        0
        #else
        32
        #endif
    }

    /// How far the stats keep from the screen's side.
    private static var statsInset: CGFloat {
        #if os(tvOS)
        0
        #else
        24
        #endif
    }

    /// The stats keep the top bar free and, on touch screens, the bottom bar with the button that hides them.
    private static var statsTop: CGFloat {
        #if os(iOS)
        60
        #elseif os(tvOS)
        56
        #else
        78
        #endif
    }

    private static var statsBottom: CGFloat {
        #if os(iOS)
        bottomControlsHeight
        #else
        0
        #endif
    }

    #if os(iOS)
    /// Whether the video shows on its own, without the black background and the controls.
    private var isVideoFloating: Bool { isDraggingVideo || model.isMiniPlayer }

    /// The black background fades out with the swipe down, revealing the page below.
    private var backgroundOpacity: CGFloat {
        model.isMiniPlayer ? 0 : 1 - fadeProgress
    }

    /// The controls fade out faster than the background, so the video soon shows on its own.
    private var overlayOpacity: CGFloat {
        model.isMiniPlayer ? 0 : max(0, 1 - fadeProgress * 2.5)
    }

    /// The video on its own: filling the screen on black, following the finger while it's swiped down,
    /// or small in the lower corner.
    private var touchVideo: some View {
        let frame = videoFrame
        // In an overlay, the video's size leaves the player's size alone. Right after a rotation, the video still has
        // the size for the screen before, which would otherwise stretch the player beyond the screen, cut it off at
        // the top and bottom, and be measured as the screen in turn, so the wrong size would stay.
        return Color.black
            .opacity(backgroundOpacity)
            .overlay(alignment: .topLeading) {
                // In picture in picture, the system's floating window owns the video view.
                VideoSurface(engineView: model.isPictureInPicture ? nil : model.engine?.videoView, cornerRadius: isVideoFloating ? 12 : 0)
                    // Before the screen is measured, the video fills it.
                    .frame(width: frame?.width, height: frame?.height)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.black)
                            .shadow(color: .black.opacity(model.isMiniPlayer ? 0.45 : 0), radius: 14, y: 4)
                    }
                    .offset(x: frame?.minX ?? 0, y: frame?.minY ?? 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    /// Where the video shows on the screen, in the screen's coordinates.
    private var videoFrame: CGRect? {
        guard screen.width > 0, screen.height > 0 else {
            return nil
        }
        if model.isMiniPlayer {
            return miniPlayerFrame.offsetBy(dx: miniOffset.width, dy: miniOffset.height)
        }
        return fullVideoFrame.offsetBy(dx: dragOffset.width, dy: dragOffset.height)
    }

    /// The video fitted into the full screen, centered.
    private var fullVideoFrame: CGRect {
        let aspectRatio = model.videoAspectRatio
        var size = CGSize(width: screen.width, height: screen.width / aspectRatio)
        if size.height > screen.height {
            size = CGSize(width: screen.height * aspectRatio, height: screen.height)
        }
        return CGRect(
            x: (screen.width - size.width) / 2,
            y: (screen.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// The mini player in the lower right corner, above the tab bar of the compact layout.
    private var miniPlayerFrame: CGRect {
        let aspectRatio = model.videoAspectRatio
        let margin: CGFloat = 12
        let isCompactLayout = horizontalSizeClass == .compact
        // Two thirds of the iPhone's width, while leaving most of the height for the page.
        let width = isCompactLayout
            ? min(screen.width * 2 / 3, screen.height * 0.4 * aspectRatio)
            : min(screen.width * 0.45, screen.height * 0.3 * aspectRatio, 360)
        let height = width / aspectRatio
        let tabBar: CGFloat = isCompactLayout ? 64 : 0
        return CGRect(
            x: screen.width - safeArea.trailing - margin - width,
            y: screen.height - safeArea.bottom - tabBar - margin - height,
            width: width,
            height: height
        )
    }

    /// Swiping down on the video shrinks it into the mini player. It starts on the video only, so dragging
    /// the seek bar or scrolling the stats leaves the player where it is.
    private var swipeDownGesture: some Gesture {
        // The video moves on its own, so the swipe is measured on the screen.
        DragGesture(minimumDistance: 20, coordinateSpace: .global)
            .onChanged { value in
                let translation = value.translation
                // A swipe starting downward or diagonally down moves the video, one sideways or upward leaves it alone.
                guard isDraggingVideo || translation.height > abs(translation.width) * 0.5 else {
                    return
                }
                isDraggingVideo = true
                follow(value)
            }
            .onEnded { value in
                finishSwipeDown(value)
            }
    }

    /// Moves the video slower than the finger until the finger reaches it, then keeps it under the finger.
    private func follow(_ value: DragGesture.Value) {
        let translation = value.translation
        // The fade follows the finger, also while the video still lags behind it.
        fadeProgress = min(1, max(0, translation.height) / 325)
        if let grabOffset {
            dragOffset = CGSize(width: translation.width + grabOffset.width, height: translation.height + grabOffset.height)
            return
        }
        let lagging = CGSize(width: translation.width * 0.3, height: translation.height * 0.3)
        dragOffset = lagging
        if fullVideoFrame.offsetBy(dx: lagging.width, dy: lagging.height).contains(value.location) {
            grabOffset = CGSize(width: lagging.width - translation.width, height: lagging.height - translation.height)
        }
    }

    /// Shrinks the video into the mini player once it's swiped far or fast enough downward, otherwise lets it snap back.
    private func finishSwipeDown(_ value: DragGesture.Value) {
        guard isDraggingVideo else {
            return
        }
        let translation = value.translation.height
        let shrinks = translation > 120 || (value.velocity.height > 700 && translation > 0)
        withAnimation(.spring(duration: 0.35)) {
            isDraggingVideo = false
            dragOffset = .zero
            grabOffset = nil
            fadeProgress = 0
            if shrinks {
                model.enterPictureInPicture()
            }
        }
    }

    /// Takes the touches on the mini player, everything around it goes to the pages below.
    private var miniPlayerTouchArea: some View {
        let frame = videoFrame ?? .zero
        // In an overlay, like the video, so it leaves the player's size alone.
        return Color.clear
            .overlay(alignment: .topLeading) {
                Color.clear
                    .contentShape(.rect)
                    .frame(width: frame.width, height: frame.height)
                    .onTapGesture {
                        expandMiniPlayer()
                    }
                    .gesture(miniPlayerGesture)
                    .accessibilityElement()
                    .accessibilityLabel(model.title)
                    .accessibilityHint("Opens the player")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Close Player") { model.close() }
                    .offset(x: frame.minX, y: frame.minY)
            }
            .ignoresSafeArea()
    }

    /// The mini player follows the finger. Swiping it to the right closes it, swiping it up opens the full player.
    private var miniPlayerGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                miniOffset = value.translation
            }
            .onEnded { value in
                let translation = value.translation
                let velocity = value.velocity
                let towardRight = translation.width > abs(translation.height) * 0.5
                let upward = -translation.height > abs(translation.width) * 0.5
                if towardRight, translation.width > 60 || velocity.width > 500 {
                    // It leaves the screen to the right.
                    withAnimation(.easeOut(duration: 0.2)) {
                        miniOffset.width = screen.width - miniPlayerFrame.minX
                    } completion: {
                        model.close()
                    }
                } else if upward, translation.height < -60 || velocity.height < -500 {
                    expandMiniPlayer()
                } else {
                    withAnimation(.spring(duration: 0.3)) {
                        miniOffset = .zero
                    }
                }
            }
    }

    private func expandMiniPlayer() {
        withAnimation(.spring(duration: 0.35)) {
            miniOffset = .zero
            model.exitPictureInPicture()
        }
    }

    private func handle(_ press: KeyPress) -> Bool {
        // Command shortcuts belong to the menu bar.
        guard !press.modifiers.contains(.command) else {
            return false
        }
        let key: PlayerModel.Key = switch press.key {
        case .space: .space
        case .leftArrow: .left
        case .rightArrow: .right
        case .upArrow: .up
        case .downArrow: .down
        case .escape: .escape
        case .return: .returnKey
        default: .character(press.characters)
        }
        return model.handleKey(key, shift: press.modifiers.contains(.shift))
    }
    #endif
}

private extension PlayerModel.Phase {
    var isFailed: Bool {
        if case .failed = self {
            return true
        }
        return false
    }
}

/// Hosts the active engine's view, swapping it when the engine changes.
#if os(macOS)
struct VideoSurface: NSViewRepresentable {
    var engineView: NSView?

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard container.subviews.first !== engineView else {
            return
        }
        container.subviews.forEach { $0.removeFromSuperview() }
        guard let engineView else {
            return
        }
        engineView.frame = container.bounds
        engineView.autoresizingMask = [.width, .height]
        container.addSubview(engineView)
    }
}
#else
struct VideoSurface: UIViewRepresentable {
    var engineView: UIView?
    var cornerRadius: CGFloat = 0

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        container.layer.cornerCurve = .continuous
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        container.layer.cornerRadius = cornerRadius
        guard container.subviews.first !== engineView else {
            return
        }
        container.subviews.forEach { $0.removeFromSuperview() }
        guard let engineView else {
            return
        }
        engineView.frame = container.bounds
        engineView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(engineView)
    }
}
#endif

// MARK: - Chrome

#if !os(tvOS)
private struct PlayerChrome: View {
    var model: PlayerModel
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            bottomBar
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 16) {
            Button {
                model.close()
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(CircleIconButtonStyle(size: 40))
            .help("Close Player (Esc)")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.title)
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                if let subtitle = model.subtitle {
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            Spacer()
            if let engine = model.engineKind {
                Text("DIRECT PLAY · \(engine.rawValue.uppercased())")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.12), in: Capsule())
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 34)
        .padding(.bottom, 40)
        .background(LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            SeekBar(model: model)
            HStack(spacing: 14) {
                Button {
                    model.togglePause()
                } label: {
                    Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 22, weight: .bold))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.appPlain)
                .help(model.isPaused ? "Play (Space)" : "Pause (Space)")

                PlayerIconButton(systemImage: AppSettings.skipSymbol(model.skipBackSeconds, forward: false),
                                 help: "Back \(Int(model.skipBackSeconds)) Seconds (←)") { model.skipBack() }
                PlayerIconButton(systemImage: AppSettings.skipSymbol(model.skipForwardSeconds, forward: true),
                                 help: "Forward \(Int(model.skipForwardSeconds)) Seconds (→)") { model.skipForward() }
                if !model.queue.isEmpty {
                    PlayerIconButton(systemImage: "forward.end.fill", help: "Next (N)") { model.playNext() }
                }
                VolumeControl(model: model)

                Text("\(Format.time(model.position)) / \(Format.time(model.duration))")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.leading, 4)

                Spacer()

                if model.duration > 0 {
                    Text("Ends at \(Date.now.addingTimeInterval(model.remaining / max(model.rate, 0.1)).formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }

                SpeedMenu(model: model)
                if !model.chapters.isEmpty {
                    ChapterMenu(model: model)
                }
                TrackMenu(title: String(localized: "Audio"), emptyMessage: String(localized: "No audio tracks"), systemImage: "waveform", options: model.audioOptions, allowsOff: false) { id in
                    if let id {
                        model.selectAudio(id)
                    }
                }
                TrackMenu(title: String(localized: "Subtitles"), emptyMessage: String(localized: "No subtitle tracks"), systemImage: "captions.bubble", options: model.subtitleOptions, allowsOff: true) { id in
                    model.selectSubtitle(id)
                }
                PlayerIconButton(systemImage: "chart.bar.xaxis", help: "Stats (I)", active: model.showStats) { model.toggleStats() }
                PlayerIconButton(systemImage: "pip.enter", help: "Picture in Picture (P)") { model.enterPictureInPicture() }
                PlayerIconButton(systemImage: model.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                 help: "Full Screen (F)") { model.toggleFullScreen() }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 50)
        .padding(.bottom, 24)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        .onHoverOrFocus { model.isInteractingWithControls = $0 }
    }
}

struct PlayerIconButton: View {
    var systemImage: String
    var help: LocalizedStringKey
    var active = false
    var action: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? palette.accent : .white.opacity(hovering ? 1 : 0.85))
                .frame(width: 32, height: 32)
                .background(.white.opacity(hovering ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.appPlain)
        .help(help)
        .onHoverOrFocus { hovering = $0 }
    }
}

private struct VolumeControl: View {
    var model: PlayerModel
    @State private var hovering = false
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            PlayerIconButton(systemImage: volumeIcon, help: "Mute (M)") { model.toggleMute() }
            if hovering {
                Slider(value: $model.volume, in: 0...100)
                    .frame(width: 90)
                    .tint(palette.accent)
                    .controlSize(.small)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .onHoverOrFocus { value in
            withAnimation(.easeOut(duration: 0.15)) {
                hovering = value
            }
        }
    }

    private var volumeIcon: String {
        if model.isMuted || model.volume == 0 {
            return "speaker.slash.fill"
        }
        return model.volume < 50 ? "speaker.wave.1.fill" : "speaker.wave.3.fill"
    }
}

#endif

struct SpeedMenu: View {
    var model: PlayerModel

    var body: some View {
        Menu {
            SpeedMenuItems(model: model)
        } label: {
            Text(model.rate == 1 ? "1×" : SpeedMenuItems.label(model.rate))
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .frame(minWidth: 32, minHeight: 32)
        }
        .menuStyle(.button)
        .buttonStyle(.menuLabel)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Playback Speed ([ and ])")
    }
}

struct SpeedMenuItems: View {
    var model: PlayerModel

    var body: some View {
        ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0], id: \.self) { rate in
            Button {
                model.setRate(rate)
            } label: {
                if rate == model.rate {
                    Label(Self.label(rate), systemImage: "checkmark")
                } else {
                    Text(Self.label(rate))
                }
            }
        }
    }

    static func label(_ rate: Double) -> String {
        rate == 1 ? String(localized: "Normal") : String(format: "%g×", rate)
    }
}

struct ChapterMenu: View {
    var model: PlayerModel

    var body: some View {
        Menu {
            ChapterMenuItems(model: model)
        } label: {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 32, height: 32)
        }
        .menuStyle(.button)
        .buttonStyle(.menuLabel)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Chapters")
    }
}

struct ChapterMenuItems: View {
    var model: PlayerModel

    var body: some View {
        ForEach(model.chapters) { chapter in
            Button {
                model.seek(to: chapter.start)
            } label: {
                let current = model.chapters.last { $0.start <= model.position + 0.5 }?.start == chapter.start
                if current {
                    Label("\(Format.time(chapter.start))  \(chapter.name)", systemImage: "checkmark")
                } else {
                    Text("\(Format.time(chapter.start))  \(chapter.name)")
                }
            }
        }
    }
}

struct TrackMenu: View {
    var title: String
    var emptyMessage: String
    var systemImage: String
    var options: [TrackOption]
    var allowsOff: Bool
    var onSelect: (String?) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        Menu {
            TrackMenuItems(title: title, emptyMessage: emptyMessage, options: options, allowsOff: allowsOff, onSelect: onSelect)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(allowsOff && options.contains(where: \.isSelected) ? palette.accent : .white.opacity(0.85))
                .frame(width: 32, height: 32)
        }
        .menuStyle(.button)
        .buttonStyle(.menuLabel)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(title)
    }
}

struct TrackMenuItems: View {
    var title: String
    var emptyMessage: String
    var options: [TrackOption]
    var allowsOff: Bool
    var onSelect: (String?) -> Void

    var body: some View {
        Section(title) {
            if allowsOff {
                Button {
                    onSelect(nil)
                } label: {
                    if options.contains(where: \.isSelected) {
                        Text("Off")
                    } else {
                        Label("Off", systemImage: "checkmark")
                    }
                }
            }
            ForEach(options) { option in
                Button {
                    onSelect(option.id)
                } label: {
                    let text = [option.title, option.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
                    if option.isSelected {
                        Label(text, systemImage: "checkmark")
                    } else {
                        Text(text)
                    }
                }
            }
            if options.isEmpty {
                Text(emptyMessage)
            }
        }
    }
}

// MARK: - Seek bar

#if !os(tvOS)
struct SeekBar: View {
    var model: PlayerModel

    @Environment(\.palette) private var palette
    @State private var hoverX: CGFloat?
    @State private var dragPosition: Double?
    @State private var preview: CGImage?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let duration = max(model.duration, 0.001)
            let shown = dragPosition ?? model.position
            let progress = min(1, max(0, shown / duration))
            let buffered = min(1, max(0, (model.position + model.bufferedAhead) / duration))
            let expanded = hoverX != nil || dragPosition != nil

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white.opacity(0.38))
                    .frame(width: width * buffered)
                Capsule().fill(palette.accent)
                    .frame(width: width * progress)
                ForEach(model.chapters.dropFirst()) { chapter in
                    Rectangle()
                        .fill(.black.opacity(0.7))
                        .frame(width: 2)
                        .offset(x: width * chapter.start / duration - 1)
                }
                Circle()
                    .fill(.white)
                    .frame(width: expanded ? 16 : 0, height: expanded ? 16 : 0)
                    .shadow(radius: 3)
                    .offset(x: width * progress - (expanded ? 8 : 0))
            }
            .frame(height: expanded ? 8 : 5)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                if let x = hoverX ?? dragPosition.map({ CGFloat($0 / duration) * width }) {
                    let time = Double(x / width) * duration
                    SeekPreview(time: time, chapter: chapterName(at: time), image: preview)
                        .fixedSize()
                        .frame(width: 240)
                        .offset(x: min(max(0, x - 120), max(0, width - 240)), y: -22)
                        .allowsHitTesting(false)
                        .task(id: Int(time / 2)) {
                            preview = await model.trickplayThumbnail(at: time)
                        }
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case let .active(location):
                    hoverX = min(max(0, location.x), width)
                case .ended:
                    hoverX = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        model.isInteractingWithControls = true
                        dragPosition = Double(min(max(0, value.location.x), width) / width) * duration
                    }
                    .onEnded { value in
                        let target = Double(min(max(0, value.location.x), width) / width) * duration
                        dragPosition = nil
                        model.seek(to: target)
                        model.isInteractingWithControls = false
                    }
            )
            .animation(.easeOut(duration: 0.12), value: expanded)
        }
        .frame(height: 22)
    }

    private func chapterName(at time: Double) -> String? {
        model.chapters.last { $0.start <= time }?.name
    }
}

#endif

struct SeekPreview: View {
    var time: Double
    var chapter: String?
    var image: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.3)))
            }
            VStack(spacing: 1) {
                Text(Format.time(time))
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                if let chapter, !chapter.isEmpty {
                    Text(chapter)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .frame(maxWidth: 220)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .shadow(color: .black.opacity(0.5), radius: 10)
    }
}

// MARK: - Overlays

private struct SubtitleOverlay: View {
    var text: String
    var scale: Double
    var raised: Bool

    var body: some View {
        VStack {
            Spacer()
            Text(text)
                .font(.system(size: 30 * scale * Self.textScale, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .shadow(color: .black, radius: 2)
                .shadow(color: .black.opacity(0.8), radius: 6)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, 80)
                .padding(.bottom, raised ? Self.raisedBottom : Self.bottom)
                .animation(.easeInOut(duration: 0.25), value: raised)
        }
    }

    /// The TV draws subtitles larger, to read from the couch, though not the controls around them.
    private static let textScale: CGFloat = Metrics.isTV ? Metrics.tvScale : 1

    /// How far the subtitles keep from the bottom, above the controls when they're visible.
    /// The TV's safe area already keeps them clear of the edge.
    private static let bottom: CGFloat = Metrics.isTV ? 20 : 60
    private static let raisedBottom: CGFloat = Metrics.isTV ? 110 : 150
}

/// The icon of play or pause, which shows in full right after pressing either, then grows as it fades out.
private struct PlayPauseFlashView: View {
    var isPaused: Bool
    @State private var faded = false

    var body: some View {
        Image(systemName: isPaused ? "pause.fill" : "play.fill")
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 88, height: 88)
            .background(.black.opacity(0.45), in: Circle())
            .scaleEffect(faded ? 1.5 : 1)
            .opacity(faded ? 0 : 1)
            .accessibilityHidden(true)
            .onAppear {
                // Slow at first, so the icon is clearly there before it fades.
                withAnimation(.easeIn(duration: PlayerModel.playPauseFlashDuration)) {
                    faded = true
                }
            }
    }
}

private struct BufferingIndicator: View {
    var progress: Double?
    var loading: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.15), lineWidth: 5)
                if let progress {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(palette.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut, value: progress)
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }
            }
            .frame(width: 64, height: 64)
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
        }
        .padding(24)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var label: String {
        if loading {
            return String(localized: "Loading…")
        }
        if let progress {
            return String(localized: "Buffering \(Int(progress * 100))%")
        }
        return String(localized: "Buffering…")
    }
}

private struct PlayerErrorView: View {
    var message: String
    var transcodingAllowed: Bool
    var onClose: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(palette.accent)
            Text("Playback failed")
                .font(.system(size: 20, weight: .bold))
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
            if !PlaybackSupport.hasMPV {
                Text(transcodingAllowed
                    ? "Tip: install mpv (`brew install mpv`) so JellyJelly can direct-play MKV, WebM, VP9, AV1, and more."
                    : "Tip: install mpv (`brew install mpv`) so JellyJelly can direct-play MKV, WebM, VP9, AV1, and more, or allow server transcoding in Settings → Playback.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }
            Button("Close", action: onClose)
                .buttonStyle(AccentButtonStyle())
        }
        .padding(36)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension MediaSegment {
    var skipTitle: String {
        switch type {
        case "Intro": String(localized: "Skip Intro")
        case "Outro": String(localized: "Skip Credits")
        case "Recap": String(localized: "Skip Recap")
        case "Preview": String(localized: "Skip Preview")
        case "Commercial": String(localized: "Skip Sponsor")
        default: String(localized: "Skip")
        }
    }
}

private struct SkipSegmentButton: View {
    var segment: MediaSegment
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(segment.skipTitle, systemImage: "forward.fill")
                .labelStyle(TrailingIconLabelStyle())
        }
        .buttonStyle(AccentButtonStyle())
        .help("Skip (S or Return)")
    }
}

/// What in the player's overlays has the remote's focus on the TV: the layer taking the remote's presses
/// while the controls are hidden, the skip button, or a button of Up Next.
private enum OverlayFocus: Hashable {
    case remote
    case skip
    case playNext
    case cancelNext
}

private struct UpNextCard: View {
    var item: BaseItem
    var remaining: Double
    /// Whether the screen is small, like the iPhone's, which gets a smaller thumbnail.
    var compact = false
    var focus: FocusState<OverlayFocus?>.Binding
    var onPlay: () -> Void
    var onCancel: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        // In one row when there's room, otherwise with the buttons below.
        ViewThatFits(in: .horizontal) {
            if compact {
                // Low, so that it stays clear of the transport controls on a phone in landscape.
                HStack(spacing: 12 * Self.size) {
                    thumbnail
                    details
                    buttons
                }
            } else {
                HStack(spacing: 14 * Self.size) {
                    thumbnail
                    VStack(alignment: .leading, spacing: 6 * Self.size) {
                        details
                        buttons
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10 * Self.size) {
                HStack(spacing: 12 * Self.size) {
                    thumbnail
                    details
                }
                buttons
            }
        }
        .padding((compact ? 10 : 14) * Self.size)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16 * Self.size, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16 * Self.size, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    /// The TV draws the card smaller, so it doesn't take over the picture.
    private static let size: CGFloat = Metrics.isTV ? 0.75 : 1

    private var thumbnail: some View {
        RemoteImage(url: app.client?.thumbURL(item, width: compact ? 240 : 400))
            .frame(width: (compact ? 96 : 160) * Self.size, height: (compact ? 54 : 90) * Self.size)
            .clipShape(RoundedRectangle(cornerRadius: (compact ? 6 : 8) * Self.size, style: .continuous))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6 * Self.size) {
            Text("UP NEXT · \(Int(remaining.rounded()))s")
                .font(.system(size: 10 * Self.size, weight: .heavy))
                .tracking(Self.size)
                .foregroundStyle(palette.accent)
                .lineLimit(1)
            Text(item.displayName)
                .font(.system(size: 14 * Self.size, weight: .bold))
                .lineLimit(2)
                .frame(maxWidth: 220 * Self.size, alignment: .leading)
            if let series = item.seriesName {
                Text(series)
                    .font(.system(size: 12 * Self.size))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8 * Self.size) {
            Button("Play Now", action: onPlay)
                .buttonStyle(AccentButtonStyle(size: Self.size))
                .focused(focus, equals: .playNext)
            Button("Cancel", action: onCancel)
                .buttonStyle(AccentButtonStyle(prominent: false, size: Self.size))
                .focused(focus, equals: .cancelNext)
        }
        .lineLimit(1)
        // The labels keep to one line; the card moves the buttons below when they don't fit beside the thumbnail.
        .fixedSize()
    }
}
