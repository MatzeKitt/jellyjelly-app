import SwiftUI

/// A field that narrows down what a page shows, with a button that clears it.
struct FilterField: View {
    @Binding var text: String
    /// A fixed width beside other controls; nil takes the whole line.
    var width: CGFloat? = 160

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(palette.tertiaryText)
            PlainTextField("Filter", text: $text)
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil)
            // The TV clears the field in its own keyboard.
            #if !os(tvOS)
            Button {
                text = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(palette.tertiaryText)
            }
            .buttonStyle(.appPlain)
            .help("Clear Filter")
            .accessibilityLabel("Clear Filter")
            // Always there, so the field doesn't grow as soon as something is typed.
            .opacity(text.isEmpty ? 0 : 1)
            .disabled(text.isEmpty)
            #endif
        }
        .padding(.horizontal, 12)
        .frame(height: Metrics.isTV ? 40 : 32)
        .filterFieldBackground()
    }
}

/// A filter field on a line of its own above a page's list, at its trailing edge. The iPhone and iPad have a
/// `FilterButton` instead.
struct FilterRow: View {
    @Binding var text: String

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            FilterField(text: $text, width: 180)
        }
    }
}

extension Metrics {
    /// Whether pages filter with a `FilterButton` and a bar at the bottom of the screen, as on the iPhone and
    /// iPad, rather than with a field among their controls, as on the Mac and the TV.
    static var filtersWithButton: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }
}

/// The iPhone's and iPad's way to filter a page: a round button among the page's buttons or beside its title,
/// which opens a bar at the bottom of the screen, like a search bar. It's highlighted while the filter is in use.
struct FilterButton: View {
    @Binding var isPresented: Bool
    var isActive: Bool
    var size: CGFloat = 42

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                isPresented = true
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .buttonStyle(CircleIconButtonStyle(size: size, active: isActive))
        .accessibilityLabel("Filter")
    }
}

extension View {
    /// The bar at the bottom of the page that a `FilterButton` opens, on the iPhone and iPad.
    @ViewBuilder
    func filterBar(text: Binding<String>, isPresented: Binding<Bool>) -> some View {
        #if os(iOS)
        safeAreaInset(edge: .bottom, spacing: 0) {
            if isPresented.wrappedValue {
                FilterBar(text: text, isPresented: isPresented)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        #else
        self
        #endif
    }
}

#if os(iOS)
/// The filter field at the bottom of the screen, above the tab bar and, while typing, the keyboard. Closing it
/// clears the filter.
private struct FilterBar: View {
    @Binding var text: String
    @Binding var isPresented: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @FocusState private var focused: Bool

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .foregroundStyle(palette.secondaryText)
                    TextField("Filter", text: $text)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                    if !text.isEmpty {
                        Button {
                            text = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(palette.tertiaryText)
                        }
                        .buttonStyle(.appPlain)
                        .accessibilityLabel("Clear Filter")
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 48)
                .contentShape(Capsule())
                .onTapGesture {
                    focused = true
                }
                .glassEffect(.regular.interactive(), in: Capsule())

                Button {
                    focused = false
                    withAnimation(.easeOut(duration: 0.2)) {
                        text = ""
                        isPresented = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
                .buttonStyle(.appPlain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("Close")
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.bottom, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .onAppear {
            focused = true
        }
        // Opening something from the results puts the keyboard away.
        .onChange(of: app.path.count) {
            focused = false
        }
        .onChange(of: app.section) {
            focused = false
        }
    }
}
#endif

/// What a filter field holds, split into words. Something matches when each word appears in one of its texts,
/// ignoring case and diacritics, so “beatles abbey” finds Abbey Road by the Beatles.
struct FilterTerm {
    let words: [String]

    init(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var isEmpty: Bool { words.isEmpty }

    func matches(_ texts: [String?]) -> Bool {
        let texts = texts.compactMap(\.self)
        return words.allSatisfy { word in
            texts.contains { $0.localizedStandardContains(word) }
        }
    }

    /// By the item's title, its series, album, and artists.
    func matches(_ item: BaseItem) -> Bool {
        isEmpty || matches([item.name, item.originalTitle, item.seriesName, item.album, item.albumArtist] + (item.artists ?? []).map(Optional.some))
    }
}
