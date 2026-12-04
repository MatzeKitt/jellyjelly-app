import SwiftUI

/// A slider. The TV has none, so there it's a bar that left and right on the remote move in steps while it has focus.
struct StepSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double

    @Environment(\.palette) private var palette
    #if os(tvOS)
    @FocusState private var focused: Bool
    #endif

    var body: some View {
        #if os(tvOS)
        HStack(spacing: 10) {
            Image(systemName: "chevron.left")
                .opacity(focused && value > range.lowerBound ? 1 : 0.25)
            GeometryReader { proxy in
                let fraction = (value - range.lowerBound) / max(range.upperBound - range.lowerBound, .ulpOfOne)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(focused ? 0.3 : 0.18))
                    Capsule().fill(palette.accent)
                        .frame(width: max(proxy.size.height, proxy.size.width * min(max(fraction, 0), 1)))
                }
            }
            .frame(height: focused ? 10 : 6)
            Image(systemName: "chevron.right")
                .opacity(focused && value < range.upperBound ? 1 : 0.25)
        }
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(.white.opacity(focused ? 0.9 : 0.4))
        .frame(height: 30)
        .padding(.horizontal, 10)
        .background(.white.opacity(focused ? 0.12 : 0), in: Capsule())
        .animation(.easeOut(duration: 0.15), value: focused)
        .focusable()
        .focused($focused)
        .onMoveCommand { direction in
            switch direction {
            case .left: value = max(range.lowerBound, value - step)
            case .right: value = min(range.upperBound, value + step)
            default: break
            }
        }
        #else
        Slider(value: $value, in: range, step: step)
            .tint(palette.accent)
        #endif
    }
}
