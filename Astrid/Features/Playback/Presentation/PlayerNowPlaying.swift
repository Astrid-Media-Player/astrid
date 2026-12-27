//
//  PlayerNowPlaying.swift
//  Astrid
//

import AppKit
import Foundation
import MediaPlayer

/// The process-wide Now Playing destination, behind a small boundary so tests
/// can drive it without touching the real system centre.
@MainActor
protocol NowPlayingInfoCenterProtocol: AnyObject {
    var nowPlayingInfo: [String: Any]? { get set }
    var playbackState: MPNowPlayingPlaybackState { get set }
}

extension MPNowPlayingInfoCenter: NowPlayingInfoCenterProtocol {}

/// Adds and removes handlers on the system's shared media commands, which
/// outlive every player.
@MainActor
struct RemoteCommandTargets {
    typealias Handler = (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus

    var add: (MPRemoteCommand, @escaping Handler) -> Any = { $0.addTarget(handler: $1) }
    var remove: (MPRemoteCommand, Any) -> Void = { $0.removeTarget($1) }
}

/// An image decoded off the main actor, ready to hand to MediaPlayer.
private nonisolated struct PreparedNowPlayingArtwork: @unchecked Sendable {
    let image: NSImage
}

/// System media controls: Now Playing, the media keys, and the menu bar.
///
/// App-level, so it is independent of which window hosts the video (§12). It
/// reports what the coordinator says happened; it never drives playback itself.
@MainActor
final class PlayerNowPlaying {
    typealias ArtworkLoader = @Sendable (ArtworkImageRequest) async throws -> ArtworkImageData

    private let center: any NowPlayingInfoCenterProtocol
    private let loadArtwork: ArtworkLoader
    private let commandTargets: RemoteCommandTargets
    private var registrations: [(command: MPRemoteCommand, target: Any)] = []
    private var artworkTask: Task<Void, Never>?
    private var artworkGeneration: UInt64 = 0

    /// Handlers the media keys invoke. Set once, by the presentation layer.
    var onPlay: (() -> Void)?
    var onPause: (() -> Void)?
    var onToggle: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    /// A relative skip in seconds, negative to go back.
    var onSkip: ((Double) -> Void)?
    var onSpeed: ((Double) -> Void)?
    /// Commands are shared by every player, so only the one described in Now
    /// Playing may change them.
    private var isDescribing = false
    private(set) var offered = PlayerMediaCommands()

    init(
        center: any NowPlayingInfoCenterProtocol = MPNowPlayingInfoCenter.default(),
        artworkPipeline: ArtworkImagePipeline = .shared,
        commandTargets: RemoteCommandTargets? = nil
    ) {
        self.center = center
        self.commandTargets = commandTargets ?? RemoteCommandTargets()
        self.loadArtwork = { try await artworkPipeline.load($0) }
    }

    init(
        center: any NowPlayingInfoCenterProtocol,
        loadArtwork: @escaping ArtworkLoader
    ) {
        self.center = center
        self.commandTargets = RemoteCommandTargets()
        self.loadArtwork = loadArtwork
    }

    /// Describes the title now playing.
    func start(
        title: String, subtitle: String?, duration: Double?,
        artwork: ArtworkImageRequest? = nil
    ) {
        configureRemoteCommandsIfNeeded()
        allow(pausing: true, toggling: true, seeking: true)
        isDescribing = true
        applyOffered()
        cancelArtwork()
        var info: [String: Any] = [MPMediaItemPropertyTitle: title]
        if let subtitle { info[MPMediaItemPropertyAlbumTitle] = subtitle }
        if let duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        center.nowPlayingInfo = info
        guard let artwork else { return }
        let generation = artworkGeneration
        artworkTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await self.loadArtwork(artwork)
                try Task.checkCancellation()
                let prepared = await Self.prepare(data)
                try Task.checkCancellation()
                guard let prepared, generation == self.artworkGeneration else { return }
                self.publish(prepared.image, generation: generation)
            } catch {
                // A cancelled or failed load leaves the previous artwork
                // cleared; ArtworkImagePipeline records the diagnostics.
            }
        }
    }

    /// Updates the position and rate the system shows.
    ///
    /// The position is source time, so the system's scrubber matches the one in
    /// the player rather than drifting by a plan's timeline offset (§5).
    func update(positionSeconds: Double, isPlaying: Bool, rate: Double = 1) {
        guard var info = center.nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = positionSeconds
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? rate : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = rate
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    /// What the system's own controls and the media keys may do. The commands
    /// are shared by every player, so each title starts with all of them.
    func allow(pausing: Bool, toggling: Bool, seeking: Bool) {
        let centre = MPRemoteCommandCenter.shared()
        for (command, isAllowed) in [
            (centre.pauseCommand, pausing), (centre.togglePlayPauseCommand, toggling),
            (centre.changePlaybackPositionCommand, seeking)
        ] where command.isEnabled != isAllowed {
            command.isEnabled = isAllowed
        }
    }

    /// Adds the commands that depend on what is playing.
    func offer(_ commands: PlayerMediaCommands) {
        guard commands != offered else { return }
        offered = commands
        if isDescribing { applyOffered() }
    }

    private func applyOffered() {
        let centre = MPRemoteCommandCenter.shared()
        centre.previousTrackCommand.isEnabled = offered.goesToPrevious
        centre.nextTrackCommand.isEnabled = offered.goesToNext
        centre.skipBackwardCommand.isEnabled = offered.skipBack != nil
        centre.skipBackwardCommand.preferredIntervals = offered.skipBack.map { [$0 as NSNumber] } ?? []
        centre.skipForwardCommand.isEnabled = offered.skipForward != nil
        centre.skipForwardCommand.preferredIntervals = offered.skipForward.map { [$0 as NSNumber] } ?? []
        centre.changePlaybackRateCommand.isEnabled = !offered.speeds.isEmpty
        centre.changePlaybackRateCommand.supportedPlaybackRates = offered.speeds.map { $0 as NSNumber }
    }

    func stop() {
        isDescribing = false
        cancelArtwork()
        for (command, target) in registrations { commandTargets.remove(command, target) }
        registrations = []
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }

    private func cancelArtwork() {
        artworkTask?.cancel()
        artworkTask = nil
        artworkGeneration &+= 1
    }

    private func publish(_ image: NSImage, generation: UInt64) {
        guard generation == artworkGeneration, var info = center.nowPlayingInfo else { return }
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        center.nowPlayingInfo = info
    }

    /// Decodes the validated image bytes away from the main actor. The
    /// original image keeps its own aspect ratio and pixel size.
    private nonisolated static func prepare(
        _ imageData: ArtworkImageData
    ) async -> PreparedNowPlayingArtwork? {
        await Task.detached(priority: .utility) {
            guard let image = NSImage(data: imageData.data),
                  image.size.width > 0, image.size.height > 0 else { return nil }
            if let width = imageData.pixelWidth, let height = imageData.pixelHeight,
               width > 0, height > 0 {
                image.size = NSSize(width: width, height: height)
            }
            return PreparedNowPlayingArtwork(image: image)
        }.value
    }

    /// Registers the transport keys once per playback. `stop` takes them away
    /// again: the commands are the system's, so a handler left behind would
    /// answer for a player that has closed.
    private func configureRemoteCommandsIfNeeded() {
        guard registrations.isEmpty else { return }
        let centre = MPRemoteCommandCenter.shared()

        register(centre.playCommand) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onPlay?()
                return .success
            }
        }
        register(centre.pauseCommand) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onPause?()
                return .success
            }
        }
        register(centre.togglePlayPauseCommand) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onToggle?()
                return .success
            }
        }
        register(centre.changePlaybackPositionCommand) { [weak self] event in
            guard let position = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            return MainActor.assumeIsolated {
                self?.onSeek?(position.positionTime)
                return .success
            }
        }
        centre.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onPrevious?()
                return .success
            }
        }
        centre.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onNext?()
                return .success
            }
        }
        for (command, direction) in [(centre.skipBackwardCommand, -1.0), (centre.skipForwardCommand, 1.0)] {
            command.addTarget { [weak self] event in
                guard let skip = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
                let seconds = skip.interval * direction
                return MainActor.assumeIsolated {
                    self?.onSkip?(seconds)
                    return .success
                }
            }
        }
        centre.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let change = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            let speed = Double(change.playbackRate)
            return MainActor.assumeIsolated {
                self?.onSpeed?(speed)
                return .success
            }
        }
    }

    private func register(_ command: MPRemoteCommand, handler: @escaping RemoteCommandTargets.Handler) {
        registrations.append((command, commandTargets.add(command, handler)))
    }
}
