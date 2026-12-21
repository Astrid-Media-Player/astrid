//
//  PlayerNowPlaying.swift
//  Astrid
//

import Foundation
import MediaPlayer

/// System media controls: Now Playing, the media keys, and the menu bar.
///
/// App-level, so it is independent of which window hosts the video (§12). It
/// reports what the coordinator says happened; it never drives playback itself.
@MainActor
final class PlayerNowPlaying {
    private var configuredRemoteCommands = false

    /// Handlers the media keys invoke. Set once, by the presentation layer.
    var onPlay: (() -> Void)?
    var onPause: (() -> Void)?
    var onToggle: (() -> Void)?
    var onSeek: ((Double) -> Void)?

    /// Describes the title now playing.
    func start(title: String, subtitle: String?, duration: Double?) {
        configureRemoteCommandsIfNeeded()
        var info: [String: Any] = [MPMediaItemPropertyTitle: title]
        if let subtitle { info[MPMediaItemPropertyAlbumTitle] = subtitle }
        if let duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Updates the position and rate the system shows.
    ///
    /// The position is source time, so the system's scrubber matches the one in
    /// the player rather than drifting by a plan's timeline offset (§5).
    func update(positionSeconds: Double, isPlaying: Bool, rate: Double = 1) {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = positionSeconds
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? rate : 0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    func stop() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    /// Registers the transport keys once. Registering twice would leave the
    /// earlier handlers in place and double-fire them.
    private func configureRemoteCommandsIfNeeded() {
        guard !configuredRemoteCommands else { return }
        configuredRemoteCommands = true
        let centre = MPRemoteCommandCenter.shared()

        centre.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onPlay?()
                return .success
            }
        }
        centre.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onPause?()
                return .success
            }
        }
        centre.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onToggle?()
                return .success
            }
        }
        centre.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            return MainActor.assumeIsolated {
                self?.onSeek?(position.positionTime)
                return .success
            }
        }
        // Skip controls do not map onto a single title, and claiming them would
        // make the system offer actions the player cannot take.
        centre.nextTrackCommand.isEnabled = false
        centre.previousTrackCommand.isEnabled = false
    }
}
