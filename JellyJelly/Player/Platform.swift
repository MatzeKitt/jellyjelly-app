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

extension View {
    /// Reports whether the pointer is over the view, or on tvOS, whether the view or something in it has focus.
    func onHoverOrFocus(perform action: @escaping (Bool) -> Void) -> some View {
        #if os(tvOS)
        modifier(FocusHover(action: action))
        #else
        onHover(perform: action)
        #endif
    }

    /// Keeps the TV's focus among the cards of a list, each marked with `keptFocus(id:)`, when the one that had it leaves,
    /// like a video that was just watched. The focus moves on to the card taking its place, where the focus engine
    /// would pick anything nearby, even outside of the list.
    func keepsFocus(among ids: [String]) -> some View {
        #if os(tvOS)
        modifier(FocusKeeper(ids: ids))
        #else
        self
        #endif
    }

    /// Marks a card in a list with `keepsFocus(among:)`.
    func keptFocus(id: String) -> some View {
        #if os(tvOS)
        modifier(KeptFocus(id: id))
        #else
        self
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

extension EnvironmentValues {
    /// Which card of the list around it has the focus.
    @Entry fileprivate var keptFocus: FocusState<String?>.Binding?
}

private struct KeptFocus: ViewModifier {
    var id: String
    @Environment(\.keptFocus) private var focus

    func body(content: Content) -> some View {
        if let focus {
            content.focused(focus, equals: id)
        } else {
            content
        }
    }
}

private struct FocusKeeper: ViewModifier {
    var ids: [String]
    @Environment(AppModel.self) private var app
    @FocusState private var focusedId: String?
    @State private var memory = FocusMemory()

    /// No card has the focus while the player or the question where to resume covers the page.
    private var isCovered: Bool { app.showsFullPlayer || app.resumePrompt != nil }

    func body(content: Content) -> some View {
        content
            .environment(\.keptFocus, $focusedId)
            .environment(\.focusMemory, memory)
            .onChange(of: focusedId) { _, id in
                if let id {
                    memory.cardId = id
                    memory.returnsFocus = true
                } else if !isCovered {
                    memory.returnsFocus = false
                }
            }
            .onChange(of: ids) { old, new in
                guard memory.returnsFocus, let id = memory.cardId, !new.contains(id), let index = old.firstIndex(of: id) else {
                    return
                }
                let remaining = Set(new)
                memory.cardId = old[index...].first(where: remaining.contains) ?? old[..<index].last(where: remaining.contains)
                if !isCovered {
                    focusedId = memory.cardId
                }
            }
            .onChange(of: app.showsFullPlayer) { _, showsFullPlayer in
                if !showsFullPlayer, memory.returnsFocus, let id = memory.cardId {
                    focusedId = id
                }
            }
    }
}
#endif

/// The card of a list with `keepsFocus(among:)` that had the focus last.
@MainActor
final class FocusMemory {
    fileprivate var cardId: String?
    /// Whether the focus belongs to the card, also while something covers it, rather than having moved out of the list.
    fileprivate var returnsFocus = false

    /// Keeps the focus in the list after an action from the card's menu, which has the focus while it's open.
    func returnFocus() {
        returnsFocus = true
    }
}

extension EnvironmentValues {
    /// Where the list around a card remembers its focus. Only set on the TV.
    @Entry var focusMemory: FocusMemory?
}

/// Picks the Mac or the touch version of text that tells how to reach something, like "Right-click" or "Touch and hold".
func platformText(mac: @autoclosure () -> String, touch: @autoclosure () -> String) -> String {
    #if os(macOS)
    mac()
    #else
    touch()
    #endif
}
