#if os(tvOS)
import SwiftUI

/// Takes the remote while the player's controls are hidden. Clicking skips the segment or plays what's next while one is
/// offered, and otherwise plays or pauses, and swiping shows the controls. While an overlay like Up Next shows, swiping
/// up or right moves the focus to it instead, and down from it shows the controls. ``TVRemoteInput`` handles the rest.
struct TVRemoteLayer: View {
    var model: PlayerModel
    /// Moves the focus to the overlay showing, if there is one.
    var focusOverlay: (() -> Void)?

    var body: some View {
        Button {
            if model.activeSegment != nil {
                model.skipActiveSegment()
            } else if model.upNext != nil {
                model.playNext()
            } else {
                model.togglePause()
            }
        } label: {
            Color.clear
                .contentShape(Rectangle())
        }
        .buttonStyle(TVBareButtonStyle())
        .ignoresSafeArea()
        .onMoveCommand { direction in
            if let focusOverlay, direction == .up || direction == .right {
                focusOverlay()
            } else {
                model.userActivity()
            }
        }
    }
}

/// The player controls for the TV: the title at the top, the timeline and the buttons at the bottom.
///
/// The timeline has the focus first. There, like in Apple's player, clicking plays and pauses, the left and right of the
/// remote skip, rewind and fast-forward, and swiping while paused moves along it. Down from it are the buttons, where the
/// click ring moves the focus.
struct TVPlayerChrome: View {
    enum Control: Hashable {
        case seekBar
        case playPause
        case back
        case forward
        case next
        case speed
        case chapters
        case audio
        case subtitles
        case stats
        case pictureInPicture
    }

    var model: PlayerModel
    @Binding var isTimelineFocused: Bool
    /// Whether an overlay like Up Next has the focus, which it keeps when the controls show.
    var overlayFocused = false

    private static let buttonSize: CGFloat = 32

    @FocusState private var focus: Control?
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 0)
            controls
        }
        .onAppear {
            if !overlayFocused {
                focus = .seekBar
            }
        }
        .onChange(of: focus) {
            isTimelineFocused = focus == .seekBar
            updateInteraction()
        }
        .onChange(of: overlayFocused) {
            // An overlay left for the controls still has the focus as they appear, and tvOS then picks one of the buttons.
            if !overlayFocused {
                focus = .seekBar
            }
            updateInteraction()
        }
        .onDisappear {
            isTimelineFocused = false
            model.isInteractingWithControls = false
        }
    }

    /// An open menu takes the focus, and the controls stay until it closes. An overlay taking it lets them hide.
    private func updateInteraction() {
        model.isInteractingWithControls = focus == nil && !overlayFocused
        model.userActivity()
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.title)
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                if let subtitle = model.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            Spacer()
            if let engine = model.engineKind {
                Text("DIRECT PLAY · \(engine.rawValue.uppercased())")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.12), in: Capsule())
            }
        }
        // The safe area keeps the controls clear of the screen's edges, and the gradients reach past it.
        .padding(.bottom, 50)
        .background(LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom), ignoresSafeAreaEdges: .all)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                model.togglePause()
            } label: {
                TVSeekBar(model: model, isFocused: focus == .seekBar)
            }
            .buttonStyle(TVBareButtonStyle())
            .focused($focus, equals: .seekBar)
            .onMoveCommand { direction in
                if direction == .down {
                    // Lands on play and pause, rather than on the button closest to the timeline's middle.
                    DispatchQueue.main.async {
                        focus = .playPause
                    }
                }
            }

            HStack(spacing: 12) {
                button(.playPause, systemImage: model.isPaused ? "play.fill" : "pause.fill", label: model.isPaused ? "Play" : "Pause") {
                    model.togglePause()
                }
                button(.back, systemImage: AppSettings.skipSymbol(model.skipBackSeconds, forward: false),
                       label: "Back \(Int(model.skipBackSeconds)) Seconds") {
                    model.skipBack()
                }
                button(.forward, systemImage: AppSettings.skipSymbol(model.skipForwardSeconds, forward: true),
                       label: "Forward \(Int(model.skipForwardSeconds)) Seconds") {
                    model.skipForward()
                }
                if !model.queue.isEmpty {
                    button(.next, systemImage: "forward.end.fill", label: "Next") {
                        model.playNext()
                    }
                }
                if model.duration > 0 {
                    Text("Ends at \(Date.now.addingTimeInterval(model.remaining / max(model.rate, 0.1)).formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.leading, 6)
                }

                Spacer(minLength: 12)

                Menu {
                    SpeedMenuItems(model: model)
                } label: {
                    Text(model.rate == 1 ? "1×" : SpeedMenuItems.label(model.rate))
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 4)
                }
                .menuStyle(.button)
                .buttonStyle(CircleIconButtonStyle(size: Self.buttonSize, expands: true))
                .focused($focus, equals: .speed)
                .accessibilityLabel("Playback Speed")
                if !model.chapters.isEmpty {
                    menu(.chapters, systemImage: "list.bullet.rectangle", label: "Chapters") {
                        ChapterMenuItems(model: model)
                    }
                }
                menu(.audio, systemImage: "waveform", label: "Audio") {
                    TrackMenuItems(title: String(localized: "Audio"), emptyMessage: String(localized: "No audio tracks"), options: model.audioOptions, allowsOff: false) { id in
                        if let id {
                            model.selectAudio(id)
                        }
                    }
                }
                menu(.subtitles, systemImage: "captions.bubble", label: "Subtitles", active: model.subtitleOptions.contains(where: \.isSelected)) {
                    TrackMenuItems(title: String(localized: "Subtitles"), emptyMessage: String(localized: "No subtitle tracks"), options: model.subtitleOptions, allowsOff: true) { id in
                        model.selectSubtitle(id)
                    }
                }
                button(.stats, systemImage: "chart.bar.xaxis", label: "Stats", active: model.showStats) {
                    model.toggleStats()
                }
                if model.canUsePictureInPicture {
                    button(.pictureInPicture, systemImage: "pip.enter", label: "Picture in Picture") {
                        model.enterPictureInPicture()
                    }
                }
            }
        }
        .padding(.top, 50)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom), ignoresSafeAreaEdges: .all)
    }

    private func button(_ control: Control, systemImage: String, label: LocalizedStringKey, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(CircleIconButtonStyle(size: Self.buttonSize, active: active))
        .focused($focus, equals: control)
        .accessibilityLabel(label)
    }

    private func menu<Content: View>(_ control: Control, systemImage: String, label: LocalizedStringKey, active: Bool = false,
                                     @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            Image(systemName: systemImage)
        }
        .menuStyle(.button)
        .buttonStyle(CircleIconButtonStyle(size: Self.buttonSize, active: active))
        .focused($focus, equals: control)
        .accessibilityLabel(label)
    }
}

/// The timeline: what's played and buffered, the chapters, and the times. With focus, it grows and previews the
/// frame at the playhead, when the server has trickplay images.
private struct TVSeekBar: View {
    var model: PlayerModel
    var isFocused: Bool

    @Environment(\.palette) private var palette
    @State private var preview: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let duration = max(model.duration, 0.001)
                let progress = min(1, max(0, model.playhead / duration))
                let buffered = min(1, max(0, (model.position + model.bufferedAhead) / duration))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white.opacity(0.38))
                        .frame(width: width * buffered)
                    Capsule().fill(isFocused ? palette.accent : .white.opacity(0.9))
                        .frame(width: width * progress)
                    ForEach(model.chapters.dropFirst()) { chapter in
                        Rectangle()
                            .fill(.black.opacity(0.7))
                            .frame(width: 2)
                            .offset(x: width * chapter.start / duration - 1)
                    }
                    if model.scrub != nil {
                        // Where canceling goes back to.
                        Capsule()
                            .fill(.white)
                            .frame(width: 3, height: 12)
                            .offset(x: width * min(1, max(0, model.position / duration)) - 1.5)
                    }
                    Circle()
                        .fill(.white)
                        .frame(width: isFocused ? 12 : 0, height: isFocused ? 12 : 0)
                        .shadow(radius: 3)
                        .offset(x: width * progress - (isFocused ? 6 : 0))
                }
                .frame(height: isFocused ? 6 : 4)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottomLeading) {
                    if isFocused {
                        VStack(spacing: 6) {
                            if let scan = model.scrub?.scan {
                                ScanBadge(scan: scan)
                            }
                            SeekPreview(time: model.playhead, chapter: model.chapters.last { $0.start <= model.playhead }?.name, image: preview)
                        }
                        .fixedSize()
                        .frame(width: 240)
                        .offset(x: min(max(0, width * progress - 120), max(0, width - 240)), y: -18)
                        .transition(.opacity)
                    }
                }
            }
            .frame(height: 14)

            HStack {
                Text(Format.time(model.playhead))
                Spacer()
                Text("-" + Format.time(max(0, model.duration - model.playhead)))
            }
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
        }
        .animation(.easeOut(duration: 0.15), value: isFocused)
        .task(id: isFocused ? Int(model.playhead / 2) : -1) {
            if isFocused {
                let image = await model.trickplayThumbnail(at: model.playhead)
                if !Task.isCancelled || image != nil {
                    preview = image
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue("\(Format.time(model.playhead)) of \(Format.time(model.duration))")
    }
}

/// Which way and how fast the video rewinds or fast-forwards.
private struct ScanBadge: View {
    var scan: PlayerModel.Scan

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: scan.forward ? "forward.fill" : "backward.fill")
            if scan.speed > 1 {
                Text(verbatim: "\(scan.speed)×")
                    .monospacedDigit()
            }
        }
        .font(.system(size: 13, weight: .bold))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.black.opacity(0.75), in: Capsule())
    }
}

/// The remote's Menu button, handled once it's released.
///
/// `onExitCommand` reacts as the button goes down. When that hides the focused controls or closes the player,
/// the release reaches whatever has focus next, which then goes back a second time, or leaves the app.
/// A recognizer on the window takes the whole press instead, while the view is on screen.
struct MenuPressHandler: UIViewRepresentable {
    var action: () -> Void

    func makeUIView(context: Context) -> MenuPressView {
        MenuPressView()
    }

    func updateUIView(_ view: MenuPressView, context: Context) {
        view.action = action
    }

    static func dismantleUIView(_ view: MenuPressView, coordinator: ()) {
        view.detach()
    }
}

final class MenuPressView: UIView {
    var action: (() -> Void)?

    private lazy var recognizer: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(pressed))
        recognizer.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        recognizer.allowedTouchTypes = []
        return recognizer
    }()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        window?.addGestureRecognizer(recognizer)
    }

    func detach() {
        recognizer.view?.removeGestureRecognizer(recognizer)
    }

    @objc private func pressed() {
        action?()
    }
}

/// A button without a focus effect of its own, for areas that only take the remote's presses.
struct TVBareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
#endif
