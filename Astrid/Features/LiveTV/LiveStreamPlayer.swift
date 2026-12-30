//
//  LiveStreamPlayer.swift
//  Astrid
//
//  Plays one live session's address and reports what the picture does. The
//  session itself, and what follows a failure, belong to `LiveSessionController`.
//

import AetherEngine
import Foundation

@MainActor
final class LiveStreamPlayer {
    /// A channel gets this long to show a picture, or to come back from a stall.
    static let pictureDeadline: TimeInterval = 25
    static let settledAfter: TimeInterval = 60

    let model: PlayerModel
    let channel: PlayerChannel
    private let engine: PlaybackEngineRouter
    private let volume: PlayerVolumeControls
    private let nowPlaying = PlayerNowPlaying()
    private let displaySleep = ActivityAssertion.video()
    /// How far back the viewer may go. At 0 they may not pause either.
    private var windowSeconds: Double
    private var hasWindow: Bool { windowSeconds > 0 }

    /// `isDecoding` when the player could not show the stream at all.
    var onFailure: ((_ isDecoding: Bool) -> Void)?
    var onDirectEnd: ((DirectLiveReader.End) -> Void)?
    private var reader: DirectLiveReader?
    var onPaused: ((Bool) -> Void)?
    var onStall: ((_ milliseconds: Int) -> Void)?
    var onSettled: (() -> Void)?

    private var isFinished = false
    private var stalledAt: Date?
    private var playingSince: Date?
    private var hasSettled = false
    private var isSeeking = false
    private var ticker: Task<Void, Never>?
    private let startedAt = Date()

    init(
        model: PlayerModel, channel: PlayerChannel, engine: PlaybackEngineRouter,
        volumeStore: PlayerVolumeStore, windowSeconds: Double
    ) {
        self.model = model
        self.channel = channel
        self.engine = engine
        volume = PlayerVolumeControls(model: model, engine: engine, store: volumeStore)
        self.windowSeconds = windowSeconds
        channel.allowsTimeshift = windowSeconds > 0
    }

    func begin(url: URL, direct: Bool, hardwareDecode: Bool, artwork: ArtworkImageRequest?) async {
        engine.observe { [weak self] event in
            MainActor.assumeIsolated { self?.apply(event) }
        }
        connectControls()
        volume.restore()
        engine.setRate(1)
        model.update(stage: .preparing)
        syncControls()
        nowPlaying.start(title: model.title, subtitle: channel.name, duration: nil, artwork: artwork)
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
        // A failure is reported through the engine's events.
        if direct {
            reader = DirectLiveReader(hardwareDecode: hardwareDecode) { [weak self] in self?.directEnded($0) }
            reader?.open(url)
        }
        try? await engine.loadLive(url, reader: reader, window: hasWindow ? windowSeconds : nil)
        guard !isFinished, !Task.isCancelled else { return }
        if model.wantsToPlay { engine.play() }
    }

    private func connectControls() {
        model.onPlay = { [weak self] in self?.play() }
        model.onPause = { [weak self] in self?.pause() }
        model.onSeek = { [weak self] in self?.seek(to: $0) }
        model.onSkip = { [weak self] in self?.seek(to: $0) }
        model.onVolumeChange = { [weak self] in self?.volume.set($0) }
        model.onToggleMute = { [weak self] in self?.volume.toggleMute() }
        channel.onGoLive = { [weak self] in self?.goLive() }
        channel.onSelectCaption = { [weak self] in self?.selectCaption($0) }
        nowPlaying.onPlay = { [weak self] in self?.play() }
        nowPlaying.onPause = { [weak self] in self?.pause() }
        nowPlaying.onToggle = { [weak self] in self?.model.togglePlayback() }
        nowPlaying.onSeek = { [weak self] in self?.seek(to: $0) }
    }

    /// The server can shorten the window of a session that is playing.
    func update(windowSeconds: Double) {
        guard !isFinished, windowSeconds != self.windowSeconds else { return }
        self.windowSeconds = windowSeconds
        channel.allowsTimeshift = hasWindow
        readWindow()
        // A paused picture stays until Play, which picks up at live.
        if !hasWindow, model.wantsToPlay, channel.window?.isAtEdge == false { goLive() }
        syncControls()
    }

    func finish() {
        isFinished = true
        reader?.close()
        ticker?.cancel()
        displaySleep.release()
        nowPlaying.stop()
    }

    // MARK: - Transport

    func play() {
        // With no rewind there is nothing to pick up from but live.
        let returnsToLive = !hasWindow || model.playReturnsToLive
        model.flashPlayPause(isPause: false)
        model.update(wantsToPlay: true)
        onPaused?(false)
        engine.play()
        if returnsToLive { goLive() }
        syncControls()
    }

    func pause() {
        guard hasWindow else { return }
        model.flashPlayPause(isPause: true)
        model.update(wantsToPlay: false)
        channel.hasSoughtWhilePaused = false
        onPaused?(true)
        engine.pause()
        stalledAt = nil
        syncControls()
    }

    func seek(to position: Double) {
        guard hasWindow, let window = channel.window else { return }
        if position >= window.end - 1 { return goLive() }
        let target = max(window.start, position)
        if !model.wantsToPlay { channel.hasSoughtWhilePaused = true }
        isSeeking = true
        model.update(positionSeconds: target)
        Task { await engine.seek(toPlayerPosition: target, tolerance: 1) }
    }

    func goLive() {
        if reader != nil { return directEnded(.jump) }
        isSeeking = true
        Task { [engine] in await engine.aetherEngine.engine?.seekToLiveEdge() }
        if !model.wantsToPlay {
            model.update(wantsToPlay: true)
            onPaused?(false)
            engine.play()
        }
        syncControls()
    }

    func selectCaption(_ id: Int?) {
        channel.selectedCaption = id
        if let id {
            engine.aetherEngine.engine?.selectSubtitleTrack(index: id)
        } else {
            engine.aetherEngine.engine?.clearSubtitle()
        }
    }

    // MARK: - Facts

    private func apply(_ event: PlaybackEngineEvent) {
        guard !isFinished else { return }
        switch event {
        case .firstFrame: showPicture()
        case .playing, .resumed: pictureMoved()
        case .paused: pictureHeld()
        case .rebuffering, .stalled: beginStall()
        case .ended: fail(isDecoding: false)
        case .failed(_, let beforeFirstFrame, _): fail(isDecoding: beforeFirstFrame)
        default: clockMoved(event)
        }
        syncControls()
    }

    private func clockMoved(_ event: PlaybackEngineEvent) {
        switch event {
        case .bufferLevel(let ahead, _): model.update(bufferedAheadSeconds: ahead)
        case .seeking: isSeeking = true
        case .seeked: isSeeking = false
        case .position(let seconds) where !isSeeking:
            model.update(positionSeconds: seconds)
            // A moving clock is the proof of a picture that a ready item is not.
            if !model.hasVideo, seconds > 0, engine.aetherEngine.engine?.hasFirstFrameReadyForDisplay == true {
                showPicture()
            }
        default: break
        }
    }

    private func pictureMoved() {
        endStall()
        isSeeking = false
        guard model.hasVideo else { return }
        model.update(isPlaying: true)
        model.update(stage: model.wantsToPlay ? .playing : .paused)
        if model.wantsToPlay { displaySleep.hold() }
    }

    private func pictureHeld() {
        model.update(isPlaying: false)
        displaySleep.release()
        if !model.wantsToPlay { model.update(stage: .paused) }
    }

    private func showPicture() {
        guard !model.hasVideo else { return }
        model.update(hasVideo: true)
        model.update(isPlaying: true)
        model.update(stage: model.wantsToPlay ? .playing : .paused)
        if model.wantsToPlay { displaySleep.hold() }
        playingSince = .now
        readWindow()
    }

    private func beginStall() {
        // A start, a pause and the viewer's own seeks are no stalls.
        guard model.hasVideo, model.wantsToPlay, !isSeeking else { return }
        if stalledAt == nil { stalledAt = .now }
        playingSince = nil
        model.update(stage: .rebuffering)
    }

    private func endStall() {
        guard let stalledAt else { return }
        self.stalledAt = nil
        playingSince = .now
        onStall?(Int(Date().timeIntervalSince(stalledAt) * 1000))
    }

    private func directEnded(_ reason: DirectLiveReader.End) {
        guard !isFinished else { return }
        finish()
        onDirectEnd?(reason)
    }

    private func fail(isDecoding: Bool) {
        if let reader { return directEnded(reader.termination ?? .decoder) }
        guard !isFinished else { return }
        finish()
        onFailure?(isDecoding)
    }

    private func tick() {
        readWindow()
        readCaptions()
        nowPlaying.update(positionSeconds: model.positionSeconds, isPlaying: model.isPlaying)
        let now = Date()
        if !model.hasVideo, now.timeIntervalSince(startedAt) > Self.pictureDeadline { return fail(isDecoding: true) }
        if let stalledAt, now.timeIntervalSince(stalledAt) > Self.pictureDeadline { return fail(isDecoding: false) }
        if !hasSettled, let playingSince, now.timeIntervalSince(playingSince) > Self.settledAfter {
            hasSettled = true
            onSettled?()
        }
    }

    private func readWindow() {
        guard let clock = engine.aetherEngine.engine?.clock else { return }
        let end = clock.seekableLiveRange?.upperBound ?? clock.liveEdgeTime
        // The engine offers all the playlist holds, which can be more than is allowed.
        let start = hasWindow ? max(clock.seekableLiveRange?.lowerBound ?? end, end - windowSeconds) : end
        let next = PlayerChannel.Window(
            start: start, end: end, behind: clock.behindLiveSeconds,
            isAtEdge: clock.isAtLiveEdge || clock.behindLiveSeconds < PlayerChannel.behindThreshold)
        if channel.window != next { channel.window = next }
    }

    private func readCaptions() {
        guard let engine = engine.aetherEngine.engine else { return }
        // macOS adds a transcription of its own behind the stream's captions, and
        // names an empty caption track on a stream that has none.
        let count = reader == nil ? channel.captionCount : engine.subtitleTracks.count
        let captions = engine.subtitleTracks.prefix(count).enumerated().map { index, track in
            PlayerChannel.Caption(
                id: track.id,
                name: track.name.isEmpty
                    ? L10n.string("Track {number}", arguments: ["number": String(index + 1)]) : track.name)
        }
        guard captions != channel.captions else { return }
        channel.captions = captions
        // The choice follows the track when the stream is set up anew.
        if let selected = channel.selectedCaption {
            selectCaption(captions.contains { $0.id == selected } ? selected : nil)
        }
    }

    private func syncControls() {
        model.update(controlsPlaying: model.wantsToPlay && model.stage != .paused)
        nowPlaying.allow(pausing: hasWindow, toggling: model.canTogglePlayback, seeking: hasWindow)
    }
}
