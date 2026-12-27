//
//  PlaybackEngine.swift
//  Astrid
//

import Foundation

/// The player, as the coordinator needs it. A protocol so the whole lifecycle
/// can be driven by a scripted engine in tests, with no AVFoundation.
///
/// Main-actor, because AVFoundation is: an `AVPlayerItem`'s status and an
/// `AVPlayer`'s transport state may only be read and changed there. Touching
/// them from another executor is not tolerated — AVFoundation cancels the
/// request it is making, which surfaces as "Operation Stopped" before the first
/// frame.
@MainActor
protocol PlaybackEngine: AnyObject {
    /// Installs a plan's media into the player and returns once the player has
    /// been handed the item. Readiness, buffering and the first frame are
    /// reported afterwards as events — loading never waits for the engine to
    /// be ready before allowing it to buffer (§"Buffering/startup").
    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws
    /// Some engines already open at the requested position.
    func prepareStart(at seconds: Double) async throws
    /// Seeks to a player-timeline position. A seek requested before the item
    /// is ready is queued and applied as soon as it is.
    func seek(toPlayerPosition seconds: Double) async
    /// Seeks for a skip button: the engine may land up to `tolerance` seconds
    /// from the target when that saves decode work.
    func seek(toPlayerPosition seconds: Double, tolerance: Double) async
    /// Requests playback to start; transport state arrives as events.
    func play()
    func pause()
    /// The player's current position on the player timeline.
    func currentPlayerPosition() -> Double
    /// The opened asset's selectable audio tracks, for the audio menu.
    func audioTrackOptions() async -> [AudioTrackOption]
    /// The rate this plan's media requests measured while receiving, as a
    /// lower bound in kbps — or nil when the engine cannot measure it, or has
    /// not received for at least a second of receiving time. Never the
    /// plan's bitrate: that is what it delivers, not how fast the link is.
    func measuredThroughputKbps() -> Int?
    /// Whether the picture is being decoded and drawn by the software route
    /// (AetherEngine's sample-buffer path), which resumes at a fixed lead and
    /// has an ample-renderer-buffer threshold of 5 s.
    var isOnSoftwareDecodeRoute: Bool { get }
    /// Conservative link headroom over the plan's clean window, when the
    /// engine can measure completed media reads for it.
    func headroomKbps(cleanPlayedMs: Int) -> Int?
    /// What the link delivered while the plan's media arrived, including any
    /// other reader that shared it: nil when the engine has no such count.
    func linkThroughputKbps() -> Int?
    /// The clean window restarted: reset the headroom meter's tallies so
    /// nothing from before counts toward `headroom_kbps`.
    func resetHeadroomMeter()
    /// Sets the player's own output volume (0...1), under the system volume.
    func setVolume(_ volume: Float)
    /// Sets the playback rate (speed). The engine keeps the value for its own
    /// reloads and applies it when playback starts, so a speed chosen
    /// mid-playback survives a plan load or recovery.
    func setRate(_ rate: Float)
    /// Facts about the player, for the coordinator and the presentation layer.
    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void)

    // Subtitles are engine-side because only the player knows what the plan's
    // selected track resolved to on this delivery (§8).
    func selectSubtitle(_ track: SubtitleTrack?) async
    func selectAudio(_ track: TrackIdentity?) async
}

extension PlaybackEngine {
    func prepareStart(at seconds: Double) async throws {
        if seconds > 0 { await seek(toPlayerPosition: seconds) }
    }

    /// Engines without a bounded tolerance seek as usual.
    func seek(toPlayerPosition seconds: Double, tolerance: Double) async {
        await seek(toPlayerPosition: seconds)
    }

    /// Engines that cannot measure media throughput report nothing, which the
    /// contract allows ("a client that cannot measure this omits it").
    func measuredThroughputKbps() -> Int? { nil }
    var isOnSoftwareDecodeRoute: Bool { false }
    func headroomKbps(cleanPlayedMs: Int) -> Int? { nil }
    /// Engines that cannot count the device's link delivery report nothing,
    /// so no learned limit rests on a reader's share alone.
    func linkThroughputKbps() -> Int? { nil }
    func resetHeadroomMeter() {}
    func setVolume(_ volume: Float) {}
    /// Engines that cannot vary speed ignore the call.
    func setRate(_ rate: Float) {}
}

/// What the engine reports. Facts only: no AVFoundation types cross this
/// boundary, so the coordinator and the view stay independent of the framework.
nonisolated enum PlaybackEngineEvent: Equatable, Sendable {
    /// The item was installed and AVPlayer is preparing it (parsing the
    /// container, probing tracks, fetching the first ranges).
    case preparing
    /// The item is ready to play: the player knows its duration and tracks and
    /// can start decoding. Not the same as having a frame on screen.
    case ready
    /// A frame reached the screen: the plan has started.
    case firstFrame
    case playing
    case paused
    /// The player is waiting for media before the first frame (startup
    /// buffering). Not a stall: the route may simply still be loading.
    case buffering(reason: String?)
    /// The player ran out of buffered media after playback began (a stall).
    case rebuffering(reason: String?)
    /// AVPlayer posted `playbackStalledNotification`.
    case stalled
    /// The player recovered from a stall.
    case resumed
    /// Buffered media ahead of the playhead, from the item's loaded ranges.
    case bufferLevel(aheadSeconds: Double?, isEmpty: Bool)
    /// The route failed. `beforeFirstFrame` separates a route that never
    /// worked from one that stopped (§6.2). `message` is the player's own
    /// error text, for the log only.
    case failed(EngineFault, beforeFirstFrame: Bool, message: String?)
    /// Playback reached the end of the media.
    case ended
    /// The player's position, for a progress sample and the scrubber.
    case position(Double)
    /// A local seek started or finished.
    case seeking
    case seeked
    /// The subtitle track the player actually selected, which may differ from
    /// the plan's request when the server fell back (§8).
    case subtitleSelection(SubtitleTrack?)
}
