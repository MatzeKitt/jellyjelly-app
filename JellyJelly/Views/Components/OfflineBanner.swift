import SwiftUI

/// Tells that the server can't be reached, so pages show what was saved and only downloads play.
/// Tapping it asks the server again. The compact layout shows it; the sidebar has its own.
struct OfflineBanner: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        Button {
            app.reconnect()
        } label: {
            Label("Offline", systemImage: "wifi.slash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.text)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.hairline))
        }
        .buttonStyle(.appPlain)
        .accessibilityHint("Tries to reach the server again")
    }
}
