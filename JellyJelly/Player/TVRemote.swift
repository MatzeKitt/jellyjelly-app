#if os(tvOS)
import GameController
import SwiftUI

/// What the player reacts to on the remote, besides moving the focus and pressing what has it.
enum TVRemoteEvent {
    /// The left or right was clicked and let go of.
    case click(forward: Bool)
    /// The left or right is being held down.
    case hold(forward: Bool)
    /// The left or right was tapped, without clicking.
    case tap(forward: Bool)
    /// A finger rests on the touch surface.
    case rest
    /// A finger moves on the touch surface, reported about once a second.
    case activity
    /// A finger swipes sideways: how far, from -2 to 2 for the whole surface, and how far per second.
    case swipe(distance: Double, speed: Double)
    /// A finger circles the click ring: how many turns, clockwise.
    case circle(turns: Double)
}

/// Reports clicks and holds on the left and right of the remote, and what the finger does on its touch surface.
///
/// tvOS doesn't tell clicks from taps by itself:
/// - Without a click ring, on the first Siri Remote, a click is a Select press wherever the finger is, so the one with
///   the focus would take it. Resting the finger on the left or right and clicking makes it an edge click here.
/// - With a click ring, or on a remote with arrow buttons, a click on the left or right is an arrow press.
/// - Tapping the left or right without clicking is an arrow press, too.
///
/// Where the finger is and whether the surface is pressed down comes from GameController. A recognizer on the window
/// takes the presses before what has the focus does.
struct TVRemoteInput: UIViewRepresentable {
    /// Whether clicks on the left and right of a surface without a ring are reported, rather than press what has the focus.
    var takesEdgeClicks: Bool
    /// Whether presses of the ring's left and right, or of arrow buttons, are reported, rather than move the focus.
    var takesArrows: Bool
    var onEvent: (TVRemoteEvent) -> Void

    func makeUIView(context: Context) -> TVRemoteInputView {
        TVRemoteInputView()
    }

    func updateUIView(_ view: TVRemoteInputView, context: Context) {
        view.recognizer.takesEdgeClicks = takesEdgeClicks
        view.recognizer.takesArrows = takesArrows
        view.onEvent = onEvent
    }

    static func dismantleUIView(_ view: TVRemoteInputView, coordinator: ()) {
        view.detach()
    }
}

final class TVRemoteInputView: UIView {
    let recognizer = TVRemotePressRecognizer()
    var onEvent: ((TVRemoteEvent) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        guard let window else {
            return
        }
        let report: (TVRemoteEvent) -> Void = { [weak self] in self?.onEvent?($0) }
        recognizer.onEvent = report
        window.addGestureRecognizer(recognizer)
        TVRemoteSurface.shared.start(for: self, onEvent: report)
    }

    func detach() {
        recognizer.view?.removeGestureRecognizer(recognizer)
        TVRemoteSurface.shared.stop(for: self)
    }
}

/// Takes presses on the left and right of the remote, and tells clicks, holds and taps apart.
final class TVRemotePressRecognizer: UIGestureRecognizer {
    private struct Press {
        var type: UIPress.PressType
        var forward: Bool
        var beganAt: TimeInterval
        var isHeld = false
    }

    /// How long a press lasts until it's a hold.
    private static let holdDuration: Duration = .milliseconds(500)

    var takesEdgeClicks = false
    var takesArrows = false
    var onEvent: ((TVRemoteEvent) -> Void)?

    private var press: Press?
    private var holdTask: Task<Void, Never>?

    init() {
        super.init(target: nil, action: nil)
        allowedPressTypes = [UIPress.PressType.select, .leftArrow, .rightArrow].map { NSNumber(value: $0.rawValue) }
        allowedTouchTypes = []
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        guard press == nil, let began = presses.first else {
            return
        }
        let forward: Bool
        switch began.type {
        case .select:
            guard takesEdgeClicks, let isRight = TVRemoteSurface.shared.isOnRightEdge else {
                state = .failed
                return
            }
            forward = isRight
        default:
            guard takesArrows else {
                state = .failed
                return
            }
            forward = began.type == .rightArrow
        }
        // Takes the whole press, so what has the focus, before or after it, doesn't react to it.
        press = Press(type: began.type, forward: forward, beganAt: began.timestamp)
        state = .began
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDuration)
            guard !Task.isCancelled, let self, let press = self.press, Self.isClick(press) else {
                return
            }
            self.press?.isHeld = true
            self.onEvent?(.hold(forward: press.forward))
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        guard let press, presses.contains(where: { $0.type == press.type }) else {
            return
        }
        state = .ended
        guard !press.isHeld else {
            return
        }
        if Self.isClick(press) {
            onEvent?(.click(forward: press.forward))
            return
        }
        let onEvent = onEvent
        Task {
            // GameController may report the surface going down slightly after UIKit reports the press.
            try? await Task.sleep(for: .milliseconds(80))
            onEvent?(Self.isClick(press) ? .click(forward: press.forward) : .tap(forward: press.forward))
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        state = press == nil ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        holdTask?.cancel()
        holdTask = nil
        press = nil
    }

    // The recognizers of what has the focus don't get to stop this one.
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    /// Whether the press pushes something down, rather than taps the touch surface.
    private static func isClick(_ press: Press) -> Bool {
        // Remotes with arrow buttons have no surface to tap.
        press.type == .select || !TVRemoteSurface.shared.isTouched || TVRemoteSurface.shared.isPressed(since: press.beganAt)
    }
}

/// The touch surface of the connected remotes, as GameController reports it.
@MainActor
final class TVRemoteSurface {
    static let shared = TVRemoteSurface()

    enum Kind {
        /// The first Siri Remote, whose surface is one button.
        case plain
        /// The later ones, with a click ring around the surface's middle.
        case ring
        /// The iPhone's remote, where tapping anywhere is Select.
        case phone
    }

    private enum Motion {
        case undecided
        case swipe
        case circle
        /// Up or down, which only moves the focus.
        case vertical
    }

    private struct Touch {
        var kind: Kind
        var start: SIMD2<Double>
        var last: SIMD2<Double>
        var lastAt: TimeInterval
        var motion: Motion = .undecided
    }

    /// How far from the middle a click counts as left or right, from 0 to 1.
    private static let edgeThreshold = 0.5
    /// How far from the middle a finger is on the click ring.
    private static let ringThreshold = 0.6
    /// How far a finger moves until it's no longer resting.
    private static let motionThreshold = 0.12
    /// How long a finger stays put until it's resting.
    private static let restDuration: Duration = .milliseconds(350)

    private var observer: NSObjectProtocol?
    private weak var owner: UIView?
    private var onEvent: ((TVRemoteEvent) -> Void)?
    private var touch: Touch?
    private var restTask: Task<Void, Never>?
    private var lastTouchedAt: TimeInterval = -.infinity
    private var lastPressedAt: TimeInterval = -.infinity
    private var lastActivityAt: TimeInterval = -.infinity
    private var isDown = false

    private var remotes: [GCMicroGamepad] {
        GCController.controllers().compactMap(\.microGamepad)
    }

    func start(for owner: UIView, onEvent: @escaping (TVRemoteEvent) -> Void) {
        self.owner = owner
        self.onEvent = onEvent
        guard observer == nil else {
            return
        }
        // A remote connects again when it wakes up.
        observer = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { notification in
            let remote = (notification.object as? GCController)?.microGamepad
            MainActor.assumeIsolated {
                if let remote {
                    TVRemoteSurface.shared.watch(remote)
                }
            }
        }
        remotes.forEach(watch)
    }

    func stop(for owner: UIView) {
        guard self.owner === owner else {
            return
        }
        self.owner = nil
        onEvent = nil
        restTask?.cancel()
    }

    private func watch(_ remote: GCMicroGamepad) {
        let kind: Kind = if remote.dpads[GCInputDirectionalCardinalDpad] != nil {
            .ring
        } else if remote.controller?.productCategory == GCProductCategoryControlCenterRemote {
            .phone
        } else {
            .plain
        }
        // Where the finger is on the surface, rather than how far it moved.
        remote.reportsAbsoluteDpadValues = true
        remote.dpad.valueChangedHandler = { _, x, y in
            MainActor.assumeIsolated {
                TVRemoteSurface.shared.fingerMoved(to: SIMD2(Double(x), Double(y)), kind: kind)
            }
        }
        remote.buttonA.pressedChangedHandler = { _, _, isPressed in
            MainActor.assumeIsolated {
                TVRemoteSurface.shared.surfacePressed(isPressed)
            }
        }
    }

    // MARK: - Clicks

    /// Whether a finger is on the surface, or was until just now: a tap's arrow press comes as the finger lifts.
    var isTouched: Bool {
        touch != nil || ProcessInfo.processInfo.systemUptime - lastTouchedAt < 0.3
    }

    /// Whether the surface is pressed down, or was since the time given, give or take the delay between UIKit and GameController.
    func isPressed(since time: TimeInterval) -> Bool {
        isDown || lastPressedAt > time - 0.05 || remotes.contains { $0.buttonA.isPressed }
    }

    /// Whether a Select press is on the right, or on the left, or `nil` in the middle.
    var isOnRightEdge: Bool? {
        // With a click ring, Select is the button in its middle, wherever the finger is on it.
        for ring in remotes.compactMap({ $0.dpads[GCInputDirectionalCardinalDpad] }) where ring.left.isPressed || ring.right.isPressed {
            return ring.right.isPressed
        }
        guard let touch, touch.kind == .plain, abs(touch.last.x) > Self.edgeThreshold, abs(touch.last.x) > abs(touch.last.y) else {
            return nil
        }
        return touch.last.x > 0
    }

    // MARK: - Touches

    func surfacePressed(_ isPressed: Bool) {
        isDown = isPressed
        lastPressedAt = ProcessInfo.processInfo.systemUptime
    }

    /// `point` reaches from -1 to 1, right and up, and is zero once the finger lifts.
    func fingerMoved(to point: SIMD2<Double>, kind: Kind) {
        let now = ProcessInfo.processInfo.systemUptime
        lastTouchedAt = now
        guard point != .zero else {
            touch = nil
            restTask?.cancel()
            return
        }
        if now - lastActivityAt > 1 {
            lastActivityAt = now
            onEvent?(.activity)
        }
        guard var touch else {
            touch = Touch(kind: kind, start: point, last: point, lastAt: now)
            restTask?.cancel()
            restTask = Task { [weak self] in
                try? await Task.sleep(for: Self.restDuration)
                guard !Task.isCancelled, let self, self.touch?.motion == .undecided else {
                    return
                }
                self.onEvent?(.rest)
            }
            return
        }
        // Clicking moves the finger a little, which isn't meant to go anywhere.
        if !isDown {
            if touch.motion == .undecided {
                touch.motion = Self.motion(from: touch.start, to: point, kind: kind)
            }
            switch touch.motion {
            case .swipe:
                let distance = point.x - touch.last.x
                onEvent?(.swipe(distance: distance, speed: abs(distance) / max(now - touch.lastAt, 0.005)))
            case .circle:
                let angle = atan2(touch.last.y, touch.last.x) - atan2(point.y, point.x)
                // The short way around, where the angle wraps.
                onEvent?(.circle(turns: remainder(angle, 2 * .pi) / (2 * .pi)))
            case .undecided, .vertical:
                break
            }
        }
        touch.last = point
        touch.lastAt = now
        self.touch = touch
    }

    /// Along the click ring it's circling, and otherwise a swipe.
    private static func motion(from start: SIMD2<Double>, to point: SIMD2<Double>, kind: Kind) -> Motion {
        let moved = point - start
        guard (moved * moved).sum().squareRoot() > motionThreshold else {
            return .undecided
        }
        let radius = (start * start).sum().squareRoot()
        if kind == .ring, radius > ringThreshold {
            let outward = abs((moved * start).sum())
            let along = abs(start.x * moved.y - start.y * moved.x)
            if along > outward {
                return .circle
            }
        }
        return abs(moved.x) > abs(moved.y) ? .swipe : .vertical
    }
}
#endif
