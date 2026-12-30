//
//  PlaybackEngineRouter.swift
//  Astrid
//

import AVFoundation
import Foundation

/// Routes each plan to the engine that can actually play it.
///
/// Aether handles originals and remote HLS. Standalone AVFoundation remains
/// for native renditions and files needing the platform demuxer.
///
/// The presentation layer listens to `onSurfaceChange` to host the right
/// surface: `AVPlayerLayer` for AVFoundation, `AetherPlayerSurface` for the
/// bundled engine.
@MainActor
final class PlaybackEngineRouter: PlaybackEngine {
    enum Surface: Equatable, Sendable {
        case avPlayer
        case aether
    }

    private(set) var avEngine: AVFoundationEngine?
    let aetherEngine: AetherPlaybackEngine
    private var handler: (@Sendable (PlaybackEngineEvent) -> Void)?
    private var volume: Float = 1
    private var rate: Float = 1
    private(set) var activeEngine: any PlaybackEngine
    private(set) var surface: Surface = .aether
    /// Fires when the surface changes (including at the first load), so the
    /// stage can swap the hosted view.
    var onSurfaceChange: ((Surface) -> Void)?

    init(
        avEngine: AVFoundationEngine? = nil,
        aetherEngine: AetherPlaybackEngine? = nil
    ) {
        let aether = aetherEngine ?? AetherPlaybackEngine()
        self.avEngine = avEngine
        self.aetherEngine = aether
        self.activeEngine = aether
    }

    /// A router over a single scripted engine, for tests that drive
    /// `PlayerSession` without AVFoundation or AetherEngine. Every operation
    /// (`load`, `play`, `observe`, …) goes to the scripted engine; the
    /// concrete engines are never touched.
    init(scriptedEngine: any PlaybackEngine) {
        aetherEngine = AetherPlaybackEngine(engine: nil)
        surface = .avPlayer
        activeEngine = scriptedEngine
        self.scriptedEngine = scriptedEngine
    }

    /// Set only by `init(scriptedEngine:)`: the sole engine this router
    /// routes to, so a test's scripted engine receives `load` and `observe`.
    private var scriptedEngine: (any PlaybackEngine)?

    static func usesAether(for plan: PlaybackPlan) -> Bool {
        if plan.delivery.isHLS {
            // The standalone adapter maps Silo's legacy rendition identities
            // onto AVMediaSelectionGroup. Keep the entire inventory switchable.
            return !plan.requiresRenditionSelection
        }
        guard plan.delivery == .originalHTTP else { return false }
        let container = plan.source?.container ?? plan.stream.container ?? ""
        if AetherPlaybackEngine.isBluRayTransport(container) {
            return ["ac3", "eac3", "aac"].contains(plan.effectiveRecipe?.audioCodec?.lowercased() ?? "")
        }
        return AetherPlaybackEngine.supports(container)
    }

    // MARK: - PlaybackEngine

    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        if let scriptedEngine {
            try await scriptedEngine.load(plan, mediaURL: mediaURL)
            return
        }
        let useAether = Self.usesAether(for: plan) && aetherEngine.engine != nil
        let presentation = plan.localHDRPlayback
        if presentation != .standard && (!useAether || presentation == .unsupported) {
            // Fail before a potentially miscoloured frame reaches the surface.
            // The session excludes this plan and asks Silo for another route.
            handler?(.failed(.failedToLoad, beforeFirstFrame: true, message: nil))
            throw EngineLoadError.itemFailed(nil)
        }
        if useAether && surface != .aether {
            avEngine?.unload()
            avEngine = nil
            activeEngine = aetherEngine
            setSurface(.aether)
        } else if !useAether && surface != .avPlayer {
            aetherEngine.unload()
            let fallback = avEngine ?? AVFoundationEngine()
            if let handler { fallback.observe(handler) }
            avEngine = fallback
            activeEngine = fallback
            setSurface(.avPlayer)
        }
        PlaybackLog.engineRouted(engine: useAether ? "aether" : "avfoundation",
                                 container: plan.source?.container ?? plan.stream.container ?? "-")
        try await activeEngine.load(plan, mediaURL: mediaURL)
    }

    /// Opens a live TV session. Live playlists always play through Aether.
    func loadLive(_ url: URL, reader: DirectLiveReader?, window: Double?) async throws {
        if surface != .aether {
            avEngine?.unload()
            avEngine = nil
            activeEngine = aetherEngine
            setSurface(.aether)
        }
        try await aetherEngine.loadLive(url, reader: reader, window: window)
    }

    private func setSurface(_ next: Surface) {
        guard surface != next else { return }
        activeEngine.setVolume(volume)
        activeEngine.setRate(rate)
        surface = next
        onSurfaceChange?(next)
    }

    /// One kick for a primed but stationary item. A pending resume seek
    /// must finish before AVPlayer is allowed to run.
    func resumeBufferedStart() {
        if surface == .avPlayer, scriptedEngine == nil {
            guard let avEngine, avEngine.isReady, !avEngine.isSeeking, avEngine.pendingSeek == nil,
                  avEngine.wantsToPlay else { return }
            avEngine.player.playImmediately(atRate: avEngine.desiredRate)
        } else {
            activeEngine.play()
        }
    }

    func prepareStart(at seconds: Double) async throws {
        try await activeEngine.prepareStart(at: seconds)
    }

    func seek(toPlayerPosition seconds: Double) async {
        await activeEngine.seek(toPlayerPosition: seconds)
    }

    func seek(toPlayerPosition seconds: Double, tolerance: Double) async {
        await activeEngine.seek(toPlayerPosition: seconds, tolerance: tolerance)
    }

    func play() {
        // The protocol's engine methods are main-actor synchronous for
        // play/pause. Both concrete engines are main-actor types, so calling
        // through the protocol is an actor-isolated direct call.
        activeEngine.play()
    }

    func pause() {
        activeEngine.pause()
    }

    func currentPlayerPosition() -> Double {
        activeEngine.currentPlayerPosition()
    }

    func audioTrackOptions() async -> [AudioTrackOption] {
        await activeEngine.audioTrackOptions()
    }

    func measuredThroughputKbps() -> Int? {
        activeEngine.measuredThroughputKbps()
    }

    var isOnSoftwareDecodeRoute: Bool {
        activeEngine.isOnSoftwareDecodeRoute
    }

    func headroomKbps(cleanPlayedMs: Int) -> Int? {
        activeEngine.headroomKbps(cleanPlayedMs: cleanPlayedMs)
    }

    func linkThroughputKbps() -> Int? {
        activeEngine.linkThroughputKbps()
    }

    func resetHeadroomMeter() {
        activeEngine.resetHeadroomMeter()
    }

    func setVolume(_ volume: Float) {
        self.volume = volume
        activeEngine.setVolume(volume)
    }

    func setRate(_ rate: Float) {
        self.rate = rate
        activeEngine.setRate(rate)
    }

    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) {
        self.handler = handler
        if let scriptedEngine {
            scriptedEngine.observe(handler)
            return
        }
        avEngine?.observe(handler)
        aetherEngine.observe(handler)
    }

    func selectSubtitle(_ track: SubtitleTrack?) async {
        await activeEngine.selectSubtitle(track)
    }

    func selectAudio(_ track: TrackIdentity?) async {
        await activeEngine.selectAudio(track)
    }

    /// Tears down whichever engine is active. Called when the player closes.
    func stop() {
        avEngine?.unload()
        aetherEngine.unload()
    }
}
