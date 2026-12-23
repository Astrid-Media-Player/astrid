//
//  AVFoundationEngine.swift
//  Astrid
//

import AVFoundation
import Foundation
import OSLog

/// Plays a Silo playback plan with AVFoundation.
///
/// The engine's whole job is to execute one `PlaybackPlan` faithfully and
/// report facts. It does not decide routes, recover sessions, or choose
/// bitrates: those belong to `PlaybackCoordinator` and the server
/// (PLAYBACK.md §4.1).
///
/// Everything the plan says about timing is honoured literally. The player is
/// seeked to `player_start_seconds` and positions are reported on the player's
/// own timeline; the coordinator applies `timeline_offset_seconds` when it
/// builds a source position (§5).
///
/// **Startup is asynchronous and never circular.** Installing an item starts
/// AVPlayer's own preparation and network buffering at once; the engine does
/// not wait for `.readyToPlay` before letting the player buffer. The item's
/// status is observed through KVO. Normal rate-based playback lets
/// AVPlayer evaluate the buffer before advancing the clock.
@MainActor
final class AVFoundationEngine: PlaybackEngine {
    /// One engine has one player and one item at a time.
    ///
    /// The player is exposed because the presentation layer attaches it to an
    /// `AVPlayerLayer` and Picture in Picture acts on that layer. Nothing else
    /// outside the engine drives the player: transport goes through the engine
    /// protocol so the coordinator stays framework-free.
    let player = AVPlayer()
    var currentItem: AVPlayerItem?
    var currentAsset: AVURLAsset?
    var timeObserver: Any?
    var observationTokens: [NSKeyValueObservation] = []
    var notificationTokens: [NSObjectProtocol] = []

    let lock = NSLock()
    var handler: (@Sendable (PlaybackEngineEvent) -> Void)?
    var sawFirstFrame = false
    var lastPlayerPosition: Double = 0
    /// Set once the first frame is on screen, so a later failure is a stopped
    /// stream rather than a route that never worked (§6.2).
    var firstFrameSeen = false
    /// Distinguishes the current load's callbacks from a superseded one's, so a
    /// late KVO callback or periodic tick for an old item cannot emit a
    /// position or a fault against the new plan.
    var generation: UInt64 = 0
    /// The most recent seek's generation. A `player.seek` completion and the
    /// periodic tick race; only the newest seek may emit its final position.
    var seekGeneration: UInt64 = 0
    var isSeeking = false
    /// True between `play()` and the first `timeControlStatus == .playing`, so
    /// a waiting state is reported as startup buffering rather than a stall.
    var wantsToPlay = false
    /// A seek requested before the item was ready. Applied once `.readyToPlay`
    /// arrives, then playback begins if `play()` was already asked for. This
    /// keeps `load`/`seek`/`play` from racing AVPlayer's preparation.
    var pendingSeek: Double?
    var prerollDeadline: Task<Void, Never>?
    var isReady = false
    /// The playback speed the viewer chose. Applied on `play()` and when a
    /// seek resumes, and kept across loads so a replan on this engine comes
    /// back at the same rate.
    var desiredRate: Float = 1

    init() {
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = true
    }

    deinit {
        // The player retains its observer blocks, so each has to be removed.
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        observationTokens.forEach { $0.invalidate() }
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - Observation

    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) {
        lock.lock(); defer { lock.unlock() }
        self.handler = handler
    }

    func emit(_ event: PlaybackEngineEvent) {
        PlaybackLog.engineEvent(event)
        lock.lock()
        let handler = self.handler
        switch event {
        case .firstFrame: sawFirstFrame = true
        case .position(let value): lastPlayerPosition = value
        default: break
        }
        lock.unlock()
        handler?(event)
    }

    var hasShownFirstFrame: Bool {
        lock.lock(); defer { lock.unlock() }
        return sawFirstFrame
    }

    // MARK: - Loading

    /// Installs the plan's media into the player and returns as soon as the
    /// item is handed to AVPlayer.
    ///
    /// It deliberately does **not** wait for `.readyToPlay`: AVPlayer starts
    /// preparing the asset and fetching the first ranges the moment the item
    /// is installed, and waiting here would delay `play()` — and therefore the
    /// only signal that lets a real player begin playback — until preparation
    /// had finished on its own. Readiness is reported asynchronously as a
    /// `.ready` event, followed by `.firstFrame` once a frame is on screen.
    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        teardown()

        // The URL is opened directly. Astrid does not yet negotiate
        // `header_authenticated_media_v1`, so the plan's media URL authorises
        // itself with its signed token and is replayed exactly as issued
        // (§3.3, gate G1). This is the access path proven to play real media.
        let asset = AVURLAsset(url: mediaURL)
        let item = AVPlayerItem(asset: asset)

        currentItem = item
        currentAsset = asset
        let loadGeneration = generation
        observe(item, generation: loadGeneration)
        player.replaceCurrentItem(with: item)
        emit(.preparing)
    }

    // MARK: - Transport

    func seek(toPlayerPosition seconds: Double) async {
        let clamped = max(0, seconds)
        guard isReady, currentItem?.status == .readyToPlay else {
            // AVPlayer ignores or defers a seek on an item that has not
            // finished preparing. Remember the target and apply it on ready.
            pendingSeek = clamped
            emit(.seeking)
            return
        }
        await performSeek(to: clamped)
    }

    func performSeek(to clamped: Double) async {
        pendingSeek = nil
        let target = clampedForSeekEnd(clamped)
        let time = CMTime(seconds: target, preferredTimescale: 600)
        seekGeneration &+= 1
        let seekID = seekGeneration
        isSeeking = true
        emit(.seeking)
        // A tolerant seek lands on the nearest keyframe/segment boundary. A
        // zero-tolerance seek makes AVPlayer decode from the preceding sync
        // sample to the exact frame, which on an HLS transcode or a long-GOP
        // stream takes seconds and is what makes scrubbing feel sluggish.
        // The landed position is read back and reported, so the scrubber
        // tells the truth about where the picture is.
        await player.seek(to: time, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
        guard seekID == seekGeneration else { return }
        isSeeking = false
        let landed = player.currentTime().seconds
        emit(.position(landed.isFinite ? landed : target))
        // The viewer wanted playback before the seek (AVPlayer keeps the rate
        // through a seek, but a waiting item can stop at zero). Resume here so
        // a seek never leaves a playing title stuck paused.
        if wantsToPlay, player.rate == 0, player.timeControlStatus != .playing {
            play()
        }
        emit(.seeked)
    }

    /// Keeps a seek inside the media: never before zero, and a hair short of
    /// the exact end, which AVPlayer treats as the end of playback.
    private func clampedForSeekEnd(_ seconds: Double) -> Double {
        let lower = max(0, seconds)
        let duration = currentItem?.duration.seconds ?? .nan
        guard duration.isFinite, duration > 0 else { return lower }
        return min(lower, max(0, duration - 0.05))
    }

    /// Asks the player to start. Transport state itself is reported by the
    /// `timeControlStatus` observer, which says whether the player actually
    /// began playing or is waiting for media.
    func play() {
        wantsToPlay = true
        guard pendingSeek == nil, !isSeeking, isReady else { return }
        guard player.rate == 0 else { return }
        guard !hasShownFirstFrame, let item = currentItem else {
            player.rate = desiredRate
            return
        }
        // Let the item fill while paused. Some routes publish no ranges
        // until rate is set, so hand off to AVPlayer after a short deadline.
        if !startIfBuffered(item), prerollDeadline == nil {
            let current = generation
            prerollDeadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, self.generation == current else { return }
                self.prerollDeadline = nil
                guard self.wantsToPlay, !self.isSeeking, self.pendingSeek == nil else { return }
                self.player.rate = self.desiredRate
            }
        }
    }

    @discardableResult
    func startIfBuffered(_ item: AVPlayerItem) -> Bool {
        guard wantsToPlay, isReady, !isSeeking, pendingSeek == nil, !hasShownFirstFrame,
              player.rate == 0, !item.isPlaybackBufferEmpty else { return false }
        let remaining = item.duration.seconds - item.currentTime().seconds
        let target = remaining.isFinite && remaining > 0 ? min(2, remaining) : 2
        guard (Self.loadedAheadSeconds(of: item) ?? 0) >= target || item.isPlaybackBufferFull else { return false }
        prerollDeadline?.cancel()
        prerollDeadline = nil
        player.rate = desiredRate
        return true
    }

    func pause() {
        prerollDeadline?.cancel()
        prerollDeadline = nil
        wantsToPlay = false
        player.pause()
    }

    /// The player's own output gain, under the system volume. Mute is the
    /// caller's state, applied here as zero gain, exactly as AetherEngine's
    /// single `volume` property works.
    func setVolume(_ volume: Float) {
        let clamped = min(max(volume, 0), 1)
        player.volume = clamped
        player.isMuted = clamped == 0
    }

    /// Sets the playback speed. The value is remembered for the next `play()`
    /// and, while the player is actually running, applied in place so the
    /// playhead keeps its position rather than restarting from zero.
    func setRate(_ rate: Float) {
        let clamped = min(max(rate, 0.5), 2.0)
        desiredRate = clamped
        // A rate change mid-playback keeps the current position: only re-rate a
        // running player, so a paused one stays paused at the new speed for the
        // next play().
        if wantsToPlay, player.rate != 0 {
            player.rate = clamped
        }
    }

    func currentPlayerPosition() -> Double {
        let time = player.currentTime().seconds
        guard time.isFinite else { return lastPlayerPosition }
        return time
    }

    // MARK: - Subtitles (§8)

    /// Applies the plan's subtitle decision.
    ///
    /// The plan is authoritative about *which* track. Subtitles off must be
    /// chosen explicitly: every HLS rendition is `AUTOSELECT=YES`, so a player
    /// left alone may turn one on from the system caption settings.
    func applySubtitleSelection(
        plan: PlaybackPlan,
        on item: AVPlayerItem,
        asset: AVURLAsset
    ) async {
        guard let group = try? await asset.loadMediaSelectionGroup(for: .legible) else {
            return
        }
        guard plan.subtitle.mode != .off else {
            item.select(nil, in: group)
            emit(.subtitleSelection(nil))
            return
        }
        // An HLS rendition is named by the plan and selectable in the legible
        // group. Text sidecars are drawn by the app's own overlay, which the
        // presentation layer owns, so the player is left with nothing selected
        // rather than a stale choice.
        guard let rendition = plan.subtitle.hlsRendition ?? plan.subtitle.inventory
            .first(where: { $0.trackID == plan.subtitle.trackID })?.hlsRendition else {
            item.select(nil, in: group)
            return
        }
        if let match = group.options.first(where: { $0.displayName == rendition.name }) {
            item.select(match, in: group)
        } else {
            item.select(nil, in: group)
        }
    }

    func selectSubtitle(_ track: SubtitleTrack?) async {
        guard let item = currentItem,
              let asset = currentAsset,
              let group = try? await asset.loadMediaSelectionGroup(for: .legible) else {
            return
        }
        guard let track else {
            if item.currentMediaSelection.selectedMediaOption(in: group) != nil {
                item.select(nil, in: group)
            }
            emit(.subtitleSelection(nil))
            return
        }
        if let rendition = track.hlsRendition {
            if let match = group.options.first(where: { $0.displayName == rendition.name }),
               item.currentMediaSelection.selectedMediaOption(in: group) != match {
                item.select(match, in: group)
            }
            emit(.subtitleSelection(track))
            return
        }
        if track.isNativelySelectable {
            let match = Self.matchLegibleOption(for: track, in: group.options)
            if item.currentMediaSelection.selectedMediaOption(in: group) != match {
                item.select(match, in: group)
            }
            emit(.subtitleSelection(match == nil ? nil : track))
            return
        }
        if item.currentMediaSelection.selectedMediaOption(in: group) != nil {
            item.select(nil, in: group)
        }
        emit(.subtitleSelection(track))
    }

    /// Selects an audio track on a direct plan by its source ordinal.
    ///
    /// AVPlayer exposes the file's own audible tracks in its media selection
    /// group, in the file's order. The plan's `selected_tracks.audio.index` is
    /// that ordinal, so a direct plan can honour a chosen audio track without
    /// the server remuxing the file. On a plan that only carries one track
    /// (a remux or transcode) there is nothing to choose.
    func selectAudio(_ track: TrackIdentity?) async {
        guard let item = currentItem,
              let asset = currentAsset,
              let group = try? await asset.loadMediaSelectionGroup(for: .audible) else { return }
        guard let track else {
            item.select(nil, in: group)
            return
        }
        let index = track.index
        if group.options.indices.contains(index) {
            item.select(group.options[index], in: group)
            return
        }
        // Some containers order the audible group differently from the
        // scanner. Fall back to the option whose identities match the plan's
        // ordinal when the bare index is out of range.
        if let match = group.options.first(where: { option in
            option.mediaType == .audio && option.displayName == track.id
        }) {
            item.select(match, in: group)
        }
    }

    /// The opened asset's audible tracks, in the order the plan's
    /// `selected_tracks.audio.index` addresses them.
    func audioTrackOptions() async -> [AudioTrackOption] {
        guard let item = currentItem,
              let asset = currentAsset,
              let group = try? await asset.loadMediaSelectionGroup(for: .audible) else { return [] }
        let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        return group.options.enumerated().map { index, option in
            let language = option.locale.map { Locale(identifier: $0.identifier).language.languageCode?.identifier ?? $0.identifier }
            let name = option.displayName
            let isAuxiliary = option.hasMediaCharacteristic(.isAuxiliaryContent)
                || option.hasMediaCharacteristic(.describesVideoForAccessibility)
            return AudioTrackOption(
                index: index,
                id: option.displayName,
                name: name,
                language: language,
                isSelected: option == selected,
                isAuxiliary: isAuxiliary)
        }
    }

    // MARK: - Teardown

    /// Stops the current item and forgets it without loading another. The
    /// router calls this when a replan moves the plan to the Aether engine.
    func unload() {
        teardown()
    }

    func teardown() {
        prerollDeadline?.cancel()
        prerollDeadline = nil
        generation &+= 1
        wantsToPlay = false
        isSeeking = false
        isReady = false
        pendingSeek = nil
        seekGeneration &+= 1
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
            timeObserver = nil
        }
        observationTokens.forEach { $0.invalidate() }
        observationTokens.removeAll()
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
        notificationTokens.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentItem = nil
        currentAsset = nil
        lock.lock()
        sawFirstFrame = false
        lastPlayerPosition = 0
        lock.unlock()
    }
}

nonisolated enum EngineLoadError: Error, Equatable {
    case itemFailed(String?)
    case timedOut
}

extension AVFoundationEngine {
/// A direct container's native embedded subtitle track can be selected by
/// matching its language, forced disposition and title against the
/// legible group AVPlayer loaded from the local/media file.
static func matchLegibleOption(
    for track: SubtitleTrack, in options: [AVMediaSelectionOption]
) -> AVMediaSelectionOption? {
    guard !options.isEmpty else { return nil }
    func languageCode(_ option: AVMediaSelectionOption) -> String? {
        option.locale.map {
            Locale(identifier: $0.identifier).language.languageCode?.identifier
                ?? $0.identifier.split(separator: "-").first.map(String.init) ?? $0.identifier
        }
    }
    let targetLanguage = track.language.map {
        Locale(identifier: $0).language.languageCode?.identifier
            ?? $0.split(separator: "-").first.map(String.init) ?? $0
    }?.lowercased()
    let languagePool: [AVMediaSelectionOption]
    if let targetLanguage {
        let matching = options.filter { languageCode($0)?.lowercased() == targetLanguage }
        languagePool = matching.isEmpty ? options : matching
    } else {
        languagePool = options
    }
    let forcedPool = languagePool.filter {
        $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
    }
    let pool: [AVMediaSelectionOption]
    if track.isForced {
        pool = forcedPool.isEmpty ? languagePool : forcedPool
    } else {
        let nonForced = languagePool.filter {
            !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
        }
        pool = nonForced.isEmpty ? languagePool : nonForced
    }
    if let title = track.label?.trimmingCharacters(in: .whitespacesAndNewlines),
       !title.isEmpty,
       let named = pool.first(where: {
           $0.displayName == title || $0.extendedLanguageTag == title
       }) {
        return named
    }
    return pool.first
}
}
