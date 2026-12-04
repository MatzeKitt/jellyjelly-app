#if os(iOS) || os(tvOS)
import AVKit
import UIKit

/// The system's picture in picture for the video player on iOS and tvOS.
///
/// The controller keeps the player layer for the whole session, so it also covers the next videos in the queue.
@MainActor
final class SystemPictureInPicture: NSObject {
    /// Picture in picture started; `automatic` when it started because the app went to the background.
    var onStart: ((_ automatic: Bool) -> Void)?
    /// The user asked to return to the app; the full player has to show the video again.
    var onRestore: (() -> Void)?
    /// Picture in picture ended without returning to the app, e.g. with its close button.
    var onDismiss: (() -> Void)?

    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    private let controller: AVPictureInPictureController?
    private var startsAutomatically = false
    private var restoring = false

    init(playerLayer: AVPlayerLayer) {
        controller = AVPictureInPictureController(playerLayer: playerLayer)
        super.init()
        controller?.delegate = self
    }

    var isActive: Bool { controller?.isPictureInPictureActive ?? false }

    /// Whether leaving the app with a playing video moves it into picture in picture.
    func setStartsAutomatically(_ value: Bool) {
        // The TV has no other apps to switch to while a video plays.
        #if os(iOS)
        controller?.canStartPictureInPictureAutomaticallyFromInline = value
        #endif
    }

    func start() {
        controller?.startPictureInPicture()
    }

    func stop() {
        controller?.stopPictureInPicture()
    }

    func dismiss() {
        onStart = nil
        onRestore = nil
        onDismiss = nil
        controller?.stopPictureInPicture()
        controller?.delegate = nil
    }
}

extension SystemPictureInPicture: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            startsAutomatically = UIApplication.shared.applicationState != .active
            restoring = false
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            onStart?(startsAutomatically)
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated {
            restoring = true
            onRestore?()
        }
        // The full player needs a moment to put the layer back on screen before the video animates into it.
        DispatchQueue.main.async {
            completionHandler(true)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            if !restoring {
                onDismiss?()
            }
            restoring = false
        }
    }
}
#endif
