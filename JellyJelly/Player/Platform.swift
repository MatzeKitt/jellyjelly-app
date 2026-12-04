import SwiftUI
#if os(macOS)
import AppKit

typealias PlatformView = NSView
typealias PlatformTextContentType = NSTextContentType
#else
import UIKit

typealias PlatformView = UIView
typealias PlatformTextContentType = UITextContentType
#endif

/// What playback can rely on, per platform.
@MainActor
enum PlaybackSupport {
    /// Whether libmpv is loaded. iOS and tvOS have no mpv, so the server transcodes what AVPlayer can't decode.
    static var hasMPV: Bool {
        #if os(macOS)
        MPVEngine.isAvailable
        #else
        false
        #endif
    }

    /// Whether items can be downloaded for offline use. The Apple TV keeps no files the system can't purge.
    nonisolated static var hasDownloads: Bool {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }
}

extension View {
    /// Reports whether the pointer is over the view, or on tvOS, whether the view or something in it has focus.
    func onHoverOrFocus(perform action: @escaping (Bool) -> Void) -> some View {
        #if os(tvOS)
        modifier(FocusHover(action: action))
        #else
        onHover(perform: action)
        #endif
    }

    /// Draws one of the system's controls at its own size on the TV, where pages are scaled up; see `tvNativeSize()`.
    func nativeControlSize() -> some View {
        #if os(tvOS)
        tvNativeSize()
        #else
        self
        #endif
    }

    /// Hides the separator of a list row; the TV's lists have none.
    func hiddenListRowSeparator() -> some View {
        #if os(tvOS)
        self
        #else
        listRowSeparator(.hidden)
        #endif
    }

    /// Lets the app's background show through a list or form; the TV's draw none.
    func hiddenScrollContentBackground() -> some View {
        #if os(tvOS)
        self
        #else
        scrollContentBackground(.hidden)
        #endif
    }

    /// Plays something when the remote's play button is pressed while the view or something in it has focus,
    /// instead of playing or pausing what's playing. The root view handles the press; see `FocusedPlayAction`.
    func playsOnPlayPause(_ action: (() -> Void)?) -> some View {
        #if os(tvOS)
        focusedValue(\.playAction, action.map(FocusedPlayAction.init))
        #else
        self
        #endif
    }

    /// Lets the text be selected and copied, where the platform can.
    func selectableText() -> some View {
        #if os(tvOS)
        self
        #else
        textSelection(.enabled)
        #endif
    }
}

/// A text field without a frame of its own, for the app's search and filter fields, which draw their own.
///
/// The TV's text field always draws a light platter. There, the text shows in the app's style, with the
/// field invisible on top of it, which still takes focus and opens the keyboard when it's clicked.
struct PlainTextField: View {
    var placeholder: LocalizedStringKey
    @Binding var text: String

    @Environment(\.palette) private var palette

    init(_ placeholder: LocalizedStringKey, text: Binding<String>) {
        self.placeholder = placeholder
        _text = text
    }

    var body: some View {
        #if os(tvOS)
        ZStack(alignment: .leading) {
            Group {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(palette.tertiaryText)
                } else {
                    Text(verbatim: text)
                        .foregroundStyle(palette.text)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Barely visible, so its light platter doesn't show, yet still there for the focus engine.
            TextField(placeholder, text: $text)
                .opacity(0.011)
        }
        #else
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
        #endif
    }
}

/// The capsule behind a filter field, which on the TV lights up while the field has focus.
private struct FilterFieldBackground: ViewModifier {
    @Environment(\.palette) private var palette
    @State private var focused = false

    func body(content: Content) -> some View {
        content
            .background(.white.opacity(focused ? 0.16 : 0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(palette.accent.opacity(focused ? 0.8 : 0), lineWidth: 1.5))
            #if os(tvOS)
            .onHoverOrFocus { focused = $0 }
            #endif
    }
}

extension View {
    func filterFieldBackground() -> some View {
        modifier(FilterFieldBackground())
    }
}

#if os(tvOS)
/// What the remote's play button plays while an item has focus, like a song or a video.
struct FocusedPlayAction {
    var run: () -> Void
}

extension FocusedValues {
    @Entry var playAction: FocusedPlayAction?
}

private struct FocusHover: ViewModifier {
    var action: (Bool) -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onChange(of: focused) { _, focused in
                action(focused)
            }
    }
}
#endif

func channelDescription(_ channels: Int) -> String {
    switch channels {
    case 1: String(localized: "Mono")
    case 2: String(localized: "Stereo")
    case 6: "5.1"
    case 8: "7.1"
    default: String(localized: "\(channels) ch", comment: "Number of audio channels")
    }
}

/// Picks the Mac or the touch version of text that tells how to reach something, like "Right-click" or "Touch and hold".
func platformText(mac: @autoclosure () -> String, touch: @autoclosure () -> String) -> String {
    #if os(macOS)
    mac()
    #else
    touch()
    #endif
}
