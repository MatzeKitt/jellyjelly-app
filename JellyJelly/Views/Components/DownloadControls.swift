import SwiftUI

/// The round download toggle on detail pages: download, cancel, retry, or remove.
struct DownloadButton: View {
    var item: BaseItem
    var size: CGFloat = 42

    @Environment(AppModel.self) private var app
    @State private var confirmingRemoval = false

    var body: some View {
        if PlaybackSupport.hasDownloads {
            control
        }
    }

    @ViewBuilder
    private var control: some View {
        let status = app.downloads.status(of: item.id)
        let progress = app.downloads.progress(of: item.id)
        button(status, progress: progress)
    }

    private func button(_ status: DownloadStatus?, progress: DownloadProgress?) -> some View {
        Button {
            switch status {
            case nil:
                app.download(item)
            case .queued, .downloading:
                app.downloads.remove(item.id)
            case .failed:
                app.downloads.retry(item.id)
            case .completed:
                confirmingRemoval = true
            }
        } label: {
            switch status {
            case nil:
                Image(systemName: "arrow.down.circle")
            case .queued:
                Image(systemName: "clock")
            case .downloading:
                DownloadingLabel(fraction: progress?.fraction ?? 0, bytesPerSecond: progress?.bytesPerSecond ?? 0, buttonSize: size)
            case .failed:
                Image(systemName: "arrow.clockwise.circle")
            case .completed:
                Image(systemName: "arrow.down.circle.fill")
            }
        }
        .buttonStyle(CircleIconButtonStyle(size: size, active: status == .completed, expands: true))
        .help(help(for: status))
        .confirmationDialog("Remove the download of “\(item.displayName)”?", isPresented: $confirmingRemoval) {
            Button("Remove Download", role: .destructive) {
                app.downloads.remove(item.id)
            }
        } message: {
            Text("It will no longer be available offline.")
        }
    }

    private func help(for status: DownloadStatus?) -> String {
        switch status {
        case nil: String(localized: "Download for Offline Viewing")
        case .queued: String(localized: "Waiting to Download (click to cancel)")
        case .downloading: String(localized: "Downloading (click to cancel)")
        case let .failed(message): String(localized: "Download failed: \(message) Click to retry.")
        case .completed: String(localized: "Downloaded (click to remove)")
        }
    }
}

/// A download button for a series, season, or channel. Asks before queueing everything.
struct ContainerDownloadButton: View {
    var container: BaseItem
    var title: String
    var fontSize: CGFloat = 14

    @Environment(AppModel.self) private var app

    var body: some View {
        if PlaybackSupport.hasDownloads {
            control
        }
    }

    @ViewBuilder
    private var control: some View {
        let downloaded = app.downloads.records(in: container).count
        Button {
            app.download(container)
        } label: {
            Label(downloaded > 0 ? String(localized: "\(title) (\(downloaded) Downloaded)") : title, systemImage: "arrow.down.circle")
                .font(.system(size: fontSize, weight: .semibold))
        }
        .buttonStyle(AccentButtonStyle(prominent: false))
    }
}

/// A small marker on cards for items that are downloaded or downloading.
struct DownloadBadge: View {
    var itemId: String

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        switch app.downloads.status(of: itemId) {
        case .completed:
            badge {
                Image(systemName: "arrow.down")
                    .font(.system(size: 10, weight: .heavy))
            }
            .help("Downloaded")
        case .queued, .downloading:
            badge {
                DownloadProgressRing(itemId: itemId, lineWidth: 2)
                    .frame(width: 12, height: 12)
            }
            .help("Downloading")
        case .failed:
            badge {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.orange)
            }
            .help("Download failed")
        case nil:
            EmptyView()
        }
    }

    private func badge(@ViewBuilder content: () -> some View) -> some View {
        content()
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(.black.opacity(0.72).shadow(.drop(radius: 3))))
            .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 1))
    }
}

/// Reads the transfer progress on its own, so only the ring redraws while bytes arrive.
struct DownloadProgressRing: View {
    var itemId: String
    var lineWidth: CGFloat = 2.5

    @Environment(AppModel.self) private var app

    var body: some View {
        ProgressRing(progress: app.downloads.progress(of: itemId)?.fraction ?? 0, lineWidth: lineWidth)
    }
}

/// The progress on an item page's download button: a ring with the percentage inside.
struct DownloadPercentRing: View {
    var fraction: Double
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            ProgressRing(progress: fraction, lineWidth: 2.5)
            Text(min(fraction, 0.99).formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down)))
                .font(.system(size: size * 0.29, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
        }
        .frame(width: size, height: size)
    }
}

/// What an item page's download button shows while downloading: the percentage ring, and once it's
/// known, the speed beside it, which widens the button into a capsule.
struct DownloadingLabel: View {
    var fraction: Double
    var bytesPerSecond: Double
    var buttonSize: CGFloat = 42

    var body: some View {
        let ring = buttonSize * 0.76
        HStack(spacing: 6) {
            DownloadPercentRing(fraction: fraction, size: ring)
            if bytesPerSecond > 0 {
                Text(Format.speed(bytesPerSecond))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.trailing, 8)
            }
        }
        // Keeps the ring where it sits in the plain circle.
        .padding(.leading, bytesPerSecond > 0 ? (buttonSize - ring) / 2 : 0)
        .animation(.easeOut(duration: 0.2), value: bytesPerSecond > 0)
    }
}

struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 2.5

    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.22), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, progress))
                .stroke(palette.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: progress)
        }
    }
}
