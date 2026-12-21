#if os(iOS)
import AVKit
import SwiftUI

/// Taps on the video: one shows or hides the controls, two on the left or right half skip back or forward.
struct TouchGestureLayer: View {
    var model: PlayerModel

    var body: some View {
        HStack(spacing: 0) {
            side { model.skipBack() }
            side { model.skipForward() }
        }
        .ignoresSafeArea()
    }

    private func side(skip: @escaping () -> Void) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: skip)
            .onTapGesture(count: 1) {
                if model.controlsVisible {
                    model.hideControls()
                } else {
                    model.userActivity()
                }
            }
    }
}

/// The player controls for touch screens: transport in the middle, the timeline and track menus at the bottom.
struct TouchPlayerChrome: View {
    var model: PlayerModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            transport
            Spacer(minLength: 0)
            bottomBar
        }
        .padding(.horizontal, sizeClass == .compact ? 16 : 28)
        .padding(.vertical, 12)
        .background {
            // An even dim for the transport in the middle, darker toward the edges for the text there.
            ZStack {
                Color.black.opacity(0.3)
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 140)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 170)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                model.close()
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(CircleIconButtonStyle(size: 40))
            .accessibilityLabel("Close Player")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.title)
                    .font(.system(size: 16, weight: .bold))
                    .lineLimit(1)
                if let subtitle = model.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            AirPlayButton()
                .frame(width: 32, height: 32)
            if model.canUsePictureInPicture {
                PlayerIconButton(systemImage: "pip.enter", help: "Picture in Picture") { model.enterPictureInPicture() }
            }
        }
    }

    private var transport: some View {
        HStack(spacing: sizeClass == .compact ? 44 : 64) {
            transportButton(AppSettings.skipSymbol(model.skipBackSeconds, forward: false), size: 28,
                            label: "Back \(Int(model.skipBackSeconds)) Seconds") { model.skipBack() }
            transportButton(model.isPaused ? "play.fill" : "pause.fill", size: 44, label: model.isPaused ? "Play" : "Pause") {
                model.togglePause()
            }
            // The buffering indicator takes the middle while loading.
            .opacity(model.showsBufferingIndicator ? 0 : 1)
            transportButton(AppSettings.skipSymbol(model.skipForwardSeconds, forward: true), size: 28,
                            label: "Forward \(Int(model.skipForwardSeconds)) Seconds") { model.skipForward() }
        }
    }

    private func transportButton(_ systemImage: String, size: CGFloat, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button {
            action()
            model.userActivity()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size * 1.8, height: size * 1.8)
                .contentShape(Circle())
        }
        .buttonStyle(.appPlain)
        .accessibilityLabel(label)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            SeekBar(model: model)
            HStack(spacing: 4) {
                Text("\(Format.time(model.position)) / \(Format.time(model.duration))")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .layoutPriority(1)
                if sizeClass != .compact, model.duration > 0 {
                    Text("Ends at \(Date.now.addingTimeInterval(model.remaining / max(model.rate, 0.1)).formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.leading, 10)
                }
                Spacer(minLength: 4)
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
                PlayerIconButton(systemImage: "chart.bar.xaxis", help: "Stats", active: model.showStats) { model.toggleStats() }
                if !model.queue.isEmpty {
                    PlayerIconButton(systemImage: "forward.end.fill", help: "Next") { model.playNext() }
                }
            }
        }
        .simultaneousGesture(
            // Keeps the controls up while scrubbing or picking a track.
            TapGesture().onEnded { model.userActivity() }
        )
    }
}

/// The system's AirPlay picker, which streams the video or its audio to another device.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.85)
        view.activeTintColor = .white
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
#endif
