#if os(tvOS)
import Foundation

/// Moving through the video with the remote, like in Apple's player: clicking the left or right skips, holding it
/// rewinds or fast-forwards, and while paused, swiping or circling the click ring moves along the timeline.
extension PlayerModel {
    /// A place on the timeline being looked for, while the video stays paused where it was.
    struct Scrub {
        var position: Double
        /// Whether the video goes on when this is canceled.
        let wasPlaying: Bool
        /// Set while rewinding or fast-forwarding.
        var scan: Scan?
    }

    struct Scan: Equatable {
        /// Seconds of video per second, at each speed.
        static let rates: [Double] = [8, 24, 48, 96]

        var forward: Bool
        /// From 1, for the slowest.
        var speed = 1
    }

    /// Subtitles shown for what's played again after skipping back.
    struct Replay {
        /// Where skipping back started, which turns the subtitles off again.
        var end: Double
        var skips = 1
    }

    /// Where the timeline shows the playhead.
    var playhead: Double { scrub?.position ?? position }

    // MARK: - Clicking and holding

    func remoteClicked(forward: Bool) {
        if let scan = scrub?.scan {
            // The same side goes through the speeds, and the other one turns around.
            scrub?.scan = scan.forward == forward ? Scan(forward: forward, speed: scan.speed % Scan.rates.count + 1) : Scan(forward: forward)
            userActivity()
        } else if scrub != nil {
            moveScrub(by: forward ? skipForwardSeconds : -skipBackSeconds)
        } else if forward {
            skipForward()
        } else {
            showSubtitlesForReplay()
            skipBack()
        }
    }

    /// Rewinds or fast-forwards until playing again, also after letting go.
    func remoteHeld(forward: Bool) {
        if let scan = scrub?.scan {
            if scan.forward != forward {
                scrub?.scan = Scan(forward: forward)
            }
            return
        }
        guard phase == .playing, duration > 0 else {
            return
        }
        note(forward ? "Fast-forwarding" : "Rewinding")
        if scrub == nil {
            scrub = Scrub(position: position, wasPlaying: !isPaused)
            engine?.pause()
        }
        scrub?.scan = Scan(forward: forward)
        userActivity()
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            var last = Date.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, let scan = self.scrub?.scan else {
                    return
                }
                let now = Date.now
                self.moveScrub(by: Scan.rates[scan.speed - 1] * now.timeIntervalSince(last) * (scan.forward ? 1 : -1))
                last = now
            }
        }
    }

    // MARK: - Scrubbing

    /// Whether swiping and circling move along the timeline: only while paused, so a brush of the surface doesn't.
    private var canScrub: Bool {
        phase == .playing && duration > 0 && isPaused && scrub?.scan == nil
    }

    /// Longer videos move further, and so do faster swipes.
    func scrub(bySwiping distance: Double, speed: Double) {
        guard canScrub else {
            return
        }
        moveScrub(by: distance * min(max(duration * 0.02, 10), 90) * (1 + min(speed / 4, 4)))
    }

    /// Finer than swiping: a turn is a minute.
    func scrub(byCircling turns: Double) {
        guard canScrub else {
            return
        }
        moveScrub(by: turns * 60)
    }

    private func moveScrub(by seconds: Double) {
        var scrub = scrub ?? Scrub(position: position, wasPlaying: false)
        scrub.position = min(max(0, scrub.position + seconds), max(0, duration - 0.5))
        self.scrub = scrub
    }

    /// Goes back to where the video was.
    func cancelScrub() {
        let wasPlaying = scrub?.wasPlaying == true
        endScrub()
        if wasPlaying {
            engine?.play()
        }
        userActivity()
    }

    func endScrub() {
        scanTask?.cancel()
        scanTask = nil
        scrub = nil
    }

    // MARK: - Subtitles for what's played again

    /// Turns subtitles on until the video is back where it was, for up to three skips.
    private func showSubtitlesForReplay() {
        if let replay {
            if replay.skips < 3 {
                self.replay?.skips += 1
            } else {
                endReplay()
            }
            return
        }
        guard !subtitleOptions.contains(where: \.isSelected), let id = defaultSubtitleId else {
            return
        }
        selectSubtitle(id)
        replay = Replay(end: position)
    }

    func endReplay() {
        guard replay != nil else {
            return
        }
        // Also clears the replay.
        selectSubtitle(nil)
    }
}
#endif
