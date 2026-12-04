#if os(tvOS)
import SwiftUI

/// Draws the layout made for the Mac larger on the TV, so it reads from the couch, by laying it out
/// `Metrics.tvScale` times smaller and scaling it up. SwiftUI renders text and symbols at the final size,
/// so they stay sharp, and the focus engine follows the scaled frames.
///
/// The system's own views, like the tab bar, menus, and alerts, are already sized for the TV and stay outside.
private struct TVCanvas: ViewModifier {
    /// Whether the page sits in a tab, whose bar floats over its top.
    var belowTabBar: Bool

    /// Where the tab bar ends, from the top of the screen.
    private static let tabBarBottom: CGFloat = 130

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let scale = Metrics.tvScale
            content
                // Pages keep clear of the tab bar or the screen's edge themselves, as on iOS.
                .environment(\.topSafeArea, max(proxy.safeAreaInsets.top, belowTabBar ? Self.tabBarBottom : 0) / scale)
                // Text without a font of its own reads at the Mac's size, not at the TV's much larger one.
                .font(.system(size: 13))
                .ignoresSafeArea()
                .frame(width: proxy.size.width / scale, height: proxy.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Shows a view laid out for the Mac at a size for the TV. Apply it to a whole screen, or with `belowTabBar`,
    /// to the page of a tab.
    func tvCanvas(belowTabBar: Bool = false) -> some View {
        modifier(TVCanvas(belowTabBar: belowTabBar))
    }

    /// Draws one of the system's controls, like a text field, inside the canvas at the size tvOS gives it,
    /// instead of scaling it up a second time.
    func tvNativeSize() -> some View {
        NativeSizeLayout {
            // The system's font for the control, not the canvas's.
            font(nil)
                .scaleEffect(1 / Metrics.tvScale)
        }
    }
}

/// Lays out its view `Metrics.tvScale` times larger than the space it takes, for a view that's scaled down
/// by the same factor.
private struct NativeSizeLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let subview = subviews.first else {
            return .zero
        }
        let size = subview.sizeThatFits(scaled(proposal))
        return CGSize(width: size.width / Metrics.tvScale, height: size.height / Metrics.tvScale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                              proposal: scaled(ProposedViewSize(bounds.size)))
    }

    private func scaled(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { $0 * Metrics.tvScale }, height: proposal.height.map { $0 * Metrics.tvScale })
    }
}
#endif
