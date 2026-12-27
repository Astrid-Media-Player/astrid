//
//  AVFoundationEngine+Observation.swift
//  Astrid
//

import AVFoundation
import Foundation

@MainActor
extension AVFoundationEngine {
    // MARK: - Observation wiring

    func observe(_ item: AVPlayerItem, generation loadGeneration: UInt64) {
        observePlayer(generation: loadGeneration)
        observeItem(item, generation: loadGeneration)
        observePeriodicTime(generation: loadGeneration)
        observeNotifications(item: item, generation: loadGeneration)
    }

    private func observePlayer(generation loadGeneration: UInt64) {
        // `timeControlStatus` distinguishes playing from buffering from paused,
        // which is exactly the stall signal the downshift policy needs.
        observationTokens.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            let reason = player.reasonForWaitingToPlay
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.timeControlStatusChanged(status, reason: reason, generation: loadGeneration)
                }
            }
        })
    }

    private func observeItem(_ item: AVPlayerItem, generation loadGeneration: UInt64) {
        observationTokens.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let message = item.error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.itemStatusChanged(status, message: message, generation: loadGeneration)
                }
            }
        })

        // Buffering depth for the scrubber's buffered indication and for
        // diagnostics. `loadedTimeRanges` is the authoritative ahead-of-playhead
        // data; it is read on the item's own KVO rather than in the UI.
        observationTokens.append(item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] item, _ in
            let ahead = Self.loadedAheadSeconds(of: item)
            let empty = item.isPlaybackBufferEmpty
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isCurrent(generation: loadGeneration) else { return }
                    self.emit(.bufferLevel(aheadSeconds: ahead, isEmpty: empty))
                    if self.prerollDeadline != nil, let current = self.currentItem {
                        self.startIfBuffered(current)
                    }
                }
            }
        })

        observationTokens.append(item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] item, _ in
            let empty = item.isPlaybackBufferEmpty
            let ahead = Self.loadedAheadSeconds(of: item)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isCurrent(generation: loadGeneration) else { return }
                    self.emit(.bufferLevel(aheadSeconds: ahead, isEmpty: empty))
                    if self.prerollDeadline != nil, let current = self.currentItem {
                        self.startIfBuffered(current)
                    }
                }
            }
        })
    }

    private func observePeriodicTime(generation loadGeneration: UInt64) {
        // The periodic observer drives progress and the scrubber, and is where
        // a frame is known to be on screen. Its queue is the main queue, so it
        // is already on the main actor.
        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated {
                self?.periodicTick(seconds, generation: loadGeneration)
            }
        }
    }

    private func observeNotifications(item: AVPlayerItem, generation loadGeneration: UInt64) {
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCurrent(generation: loadGeneration) else { return }
                self.emit(.ended)
            }
        })
        // A failure after playback began is a dropped stream, not a bad route.
        // The notification names the reason: on a progressive stream an
        // incomplete response is the server aborting the remux, not the end of
        // the title (protocol §5).
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let message = error?.localizedDescription
            MainActor.assumeIsolated {
                guard let self, self.isCurrent(generation: loadGeneration) else { return }
                self.emit(.failed(.lostStream, beforeFirstFrame: !self.hasShownFirstFrame, message: message))
            }
        })
        // The item posted a stall: media is not arriving fast enough. This is
        // separate from `waitingToPlayAtSpecifiedRate`, which also covers the
        // startup wait before a frame has ever been seen.
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCurrent(generation: loadGeneration) else { return }
                self.emit(.stalled)
            }
        })
    }

    func isCurrent(generation loadGeneration: UInt64) -> Bool {
        loadGeneration == generation
    }

    func timeControlStatusChanged(
        _ status: AVPlayer.TimeControlStatus,
        reason: AVPlayer.WaitingReason?,
        generation loadGeneration: UInt64
    ) {
        guard isCurrent(generation: loadGeneration) else { return }
        switch status {
        case .playing:
            isSeeking = false
            emit(.playing)
        case .paused:
            // A pause (requested or otherwise) is not a stall.
            if !isSeeking { emit(.paused) }
        case .waitingToPlayAtSpecifiedRate:
            // Distinguish a player waiting because the route is still starting
            // from a stream that is rebuffering mid-playback: the first frame
            // decides which.
            guard !isSeeking else { return }
            let description = reason.map { Self.describe($0) }
            emit(hasShownFirstFrame ? .rebuffering(reason: description) : .buffering(reason: description))
        @unknown default:
            break
        }
    }

    func itemStatusChanged(
        _ status: AVPlayerItem.Status,
        message: String?,
        generation loadGeneration: UInt64
    ) {
        guard isCurrent(generation: loadGeneration) else { return }
        switch status {
        case .readyToPlay:
            isReady = true
            emit(.ready)
            startAfterReady()
        case .failed:
            emit(.failed(.failedToLoad, beforeFirstFrame: !hasShownFirstFrame, message: message))
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    func periodicTick(_ seconds: Double, generation loadGeneration: UInt64) {
        guard isCurrent(generation: loadGeneration), seconds.isFinite else { return }
        guard player.timeControlStatus == .playing || !isSeeking else { return }
        if !hasShownFirstFrame, player.timeControlStatus == .playing {
            emit(.firstFrame)
        }
        emit(.position(seconds))
    }

    /// Applies a start position that was requested while the item was still
    /// preparing, then begins playback if the viewer asked for it.
    func startAfterReady() {
        if let pending = pendingSeek {
            let current = generation
            Task { [weak self] in
                guard let self, self.isCurrent(generation: current), self.pendingSeek == pending else { return }
                await self.performSeek(to: pending, tolerance: self.pendingSeekTolerance)
            }
        } else if wantsToPlay {
            play()
        }
    }

    nonisolated static func describe(_ reason: AVPlayer.WaitingReason?) -> String {
        switch reason {
        case .evaluatingBufferingRate?: "evaluatingBufferingRate"
        case .toMinimizeStalls?: "toMinimizeStalls"
        case .waitingForCoordinatedPlayback?: "waitingForCoordinatedPlayback"
        case .interstitialEvent?: "interstitialEvent"
        case .none: "unknown"
        default: "other"
        }
    }

    /// Seconds of media buffered ahead of the playhead, from the item's own
    /// loaded ranges. Nil when the item reports none (for example before the
    /// first range arrives).
    nonisolated static func loadedAheadSeconds(of item: AVPlayerItem) -> Double? {
        let time = item.currentTime()
        guard time.isNumeric else { return nil }
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            guard range.containsTime(time) || range.end == time else { continue }
            let ahead = (range.end - time).seconds
            return ahead.isFinite ? max(0, ahead) : nil
        }
        return nil
    }

}
