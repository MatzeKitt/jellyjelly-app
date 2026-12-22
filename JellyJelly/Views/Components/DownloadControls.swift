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

/// A download button for a series, season, or channel: downloads what's missing, cancels while downloading, or
/// removes once everything is downloaded.
struct ContainerDownloadButton: View {
    var container: BaseItem
    var title: String
    var fontSize: CGFloat = 14
    /// Draws the round icon button of a page's header, with the title as its help.
    var round = false

    @Environment(AppModel.self) private var app
    /// Everything in the container, once known, to tell whether all of it is downloaded.
    @State private var itemIds: [String]?
    @State private var confirmingRemoval = false

    var body: some View {
        if PlaybackSupport.hasDownloads {
            control
                // Loads again when the page reloads with new items.
                .task(id: "\(container.id)|\(container.childCount ?? 0)|\(container.recursiveItemCount ?? 0)") {
                    itemIds = try? await app.videos(of: container).map(\.id)
                }
        }
    }

    @ViewBuilder
    private var control: some View {
        let ids = itemIds ?? []
        let statuses = ids.map { app.downloads.status(of: $0) }
        let completed = statuses.filter { $0 == .completed }.count
        let pending = statuses.contains { $0 == .queued || $0 == .downloading }
        let isComplete = !ids.isEmpty && completed == ids.count
        let downloaded = app.downloads.records(in: container).count
        Button {
            if isComplete {
                confirmingRemoval = true
            } else if pending {
                for id in ids where [.queued, .downloading].contains(app.downloads.status(of: id)) {
                    app.downloads.remove(id)
                }
            } else {
                app.download(container)
            }
        } label: {
            if round {
                if pending {
                    DownloadingLabel(fraction: app.downloads.transfer(of: ids).fraction,
                                     bytesPerSecond: app.downloads.transfer(of: ids).bytesPerSecond)
                } else {
                    Image(systemName: isComplete ? "arrow.down.circle.fill" : "arrow.down.circle")
                }
            } else {
                Group {
                    if isComplete {
                        Label("Downloaded", systemImage: "arrow.down.circle.fill")
                    } else if pending {
                        Label {
                            Text(String(localized: "Downloading (\(completed) of \(ids.count))"))
                        } icon: {
                            ProgressRing(progress: app.downloads.transfer(of: ids).fraction, lineWidth: 2)
                                .frame(width: fontSize, height: fontSize)
                        }
                    } else {
                        Label(downloaded > 0 ? String(localized: "\(title) (\(downloaded) Downloaded)") : title, systemImage: "arrow.down.circle")
                    }
                }
                .font(.system(size: fontSize, weight: .semibold))
            }
        }
        .modifier(ContainerDownloadButtonStyle(round: round, active: isComplete))
        .help(isComplete ? String(localized: "Downloaded (click to remove)") : pending ? String(localized: "Downloading (click to cancel)") : round ? title : "")
        .confirmationDialog("Remove the downloads of “\(container.displayName)”?", isPresented: $confirmingRemoval) {
            Button("Remove Downloads", role: .destructive) {
                app.removeDownload(container)
            }
        } message: {
            Text("The videos will no longer be available offline.")
        }
    }
}

private struct ContainerDownloadButtonStyle: ViewModifier {
    var round: Bool
    var active: Bool

    func body(content: Content) -> some View {
        if round {
            content.buttonStyle(CircleIconButtonStyle(size: 42, active: active, expands: true))
        } else {
            content.buttonStyle(AccentButtonStyle(prominent: false))
        }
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
