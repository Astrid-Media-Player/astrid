//
//  AetherPlaybackEngine.swift
//  Astrid
//

import AetherEngine
import AVFoundation
import Combine
import Foundation

/// Plays original files and mounts Silo HLS through Aether's native
/// remote route. Silo timelines are converted by the coordinator exactly once.
@MainActor
final class AetherPlaybackEngine: PlaybackEngine {
    /// The shared engine. AetherEngine is designed to outlive titles ("one
    /// engine per app"), and Astrid plays one title at a time.
    static let shared: AetherEngine? = {
        do {
            return try AetherEngine()
        } catch {
            PlaybackLog.aetherUnavailable(error)
            return nil
        }
    }()

    /// Container tokens (the scanner's own vocabulary) routed to this engine.
    // Blu-ray transports have a codec-specific route. Exclude them from
    // unconditional software, HDR and audio-shaping claims.
    nonisolated static let containers = Set(DecodeCapabilities.containerInventory).subtracting(["m2ts", "mts"])

    nonisolated static func isBluRayTransport(_ container: String) -> Bool {
        ["m2ts", "mts"].contains(container.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    nonisolated static func supports(_ container: String) -> Bool {
        containers.contains(container.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var watch: WatchState?

    /// The engine instance for the presentation surface. Nil when the shared
    /// engine could not be created.
    let engine: AetherEngine?
    var mixToStereo = false
    var settings = LocalPlaybackSettings()
    var onSettings: ((LocalPlaybackSettings?) -> Void)?
    var pictureTask: Task<Void, Never>?
    var delayTask: Task<Void, Never>?

    private let lock = NSLock()
    private var handler: (@Sendable (PlaybackEngineEvent) -> Void)?
    private var cancellables: Set<AnyCancellable> = []
    private var hasShownFirstFrame = false
    private var failedForCurrentLoad = false
    private var lastEmittedPosition: Double = -1
    /// The start position the current load was issued with, so the coordinator's
    /// follow-up seek to the same place does not restart the pipeline.
    private var loadedStartPosition: Double?
    /// What the engine's reader received from the Silo origin, for the plan's
    /// measured throughput (`throughput_kbps`, `observed_throughput_kbps`,
    /// `headroom_kbps`) and the clean window's headroom.
    private var readMeter = UpstreamReadMeter()
    private var interfaceCounter = InterfaceReceiveCounter()
    var onStartupProgress: ((Double?) -> Void)?

    /// A stalled seek can land minutes later. Keep its identity until
    /// another seek supersedes it or the matching frame actually lands.
    private var activeSeekID: UInt64?
    var decoderDiagnostics: [String: String] {
        guard let engine else { return [:] }
        var values: [String: String] = [:]
        values["decoder_name"] = engine.activeVideoDecoder
        values["audio_decoder_name"] = engine.activeAudioDecoder
        // Stream copy and bridging describe the input to AVPlayer, not its output.
        if engine.audioDelivery == .decoded { values["audio_output_mode"] = "pcm" }
        return values
    }

    /// Whether the picture is on the software decode route right now.
    var isOnSoftwareDecodeRoute: Bool { engine?.videoRoute == .software }

    init(engine: AetherEngine? = AetherPlaybackEngine.shared) {
        self.engine = engine
        subscribe()
    }

    // MARK: - Observation

    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) {
        lock.lock(); defer { lock.unlock() }
        self.handler = handler
    }

    private func emit(_ event: PlaybackEngineEvent) {
        PlaybackLog.engineEvent(event)
        lock.lock()
        let handler = self.handler
        switch event {
        case .firstFrame: hasShownFirstFrame = true
        default: break
        }
        lock.unlock()
        handler?(event)
    }

    private var hasShownFrame: Bool {
        lock.lock(); defer { lock.unlock() }
        return hasShownFirstFrame
    }

    /// Wires AetherEngine's published state to the event vocabulary.
    ///
    /// Subscriptions live on the engine, not on a load, because the engine
    /// outlives titles; events for a load that has been superseded are dropped
    /// by checking that our `loadedStartPosition` is still set and by the
    /// `Generation` counter.
    private var generation: UInt64 = 0

    private func subscribe() {
        guard let engine else { return }
        cancellables.removeAll()
        engine.$activeAudioDecoder.combineLatest(engine.$activeVideoDecoder, engine.$audioDelivery)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.loadedStartPosition != nil else { return }
                    self.publishSettings()
                }
            }
            .store(in: &cancellables)
        engine.$startupProgress
            .dropFirst()
            .sink { [weak self] progress in
                MainActor.assumeIsolated {
                    guard let self, self.loadedStartPosition != nil else { return }
                    // Reserve the last step for Astrid's moving-clock check.
                    self.onStartupProgress?(progress.map { Double($0.completed) / Double($0.total + 1) })
                }
            }
            .store(in: &cancellables)
        engine.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated { self?.stateChanged(state) }
            }
            .store(in: &cancellables)
        engine.$playbackPhase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                // Aether publishes buffering separately from transport state.
                // A rebuffer can end while the transport state stays playing,
                // so waiting for another state change can leave a stall open.
                MainActor.assumeIsolated {
                    guard let self, self.loadedStartPosition != nil else { return }
                    switch phase {
                    case .playing: self.emit(.resumed)
                    case .rebuffering: self.emit(.rebuffering(reason: nil))
                    case .stalled(let reconnecting):
                        self.emit(reconnecting ? .rebuffering(reason: "reconnecting") : .stalled)
                    case .loading:
                        if !self.hasShownFrame { self.emit(.buffering(reason: nil)) }
                    default:
                        break
                    }
                }
            }
            .store(in: &cancellables)
        // The seek lifecycle is its own signal: `.began`/`.landed`/`.stalled`/
        // `.superseded`/`.rejected` say exactly which target settled and whether
        // a newer seek took over, so a superseded seek never reports a stale
        // landing (AetherEngine's `SeekEvent` contract).
        engine.seekEvents
            .sink { [weak self] event in
                MainActor.assumeIsolated { self?.seekEventChanged(event) }
            }
            .store(in: &cancellables)
        engine.$hasFirstFrameReadyForDisplay
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ready in
                MainActor.assumeIsolated { self?.firstFrameChanged(ready) }
            }
            .store(in: &cancellables)
        engine.clock.$currentTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] time in
                MainActor.assumeIsolated { self?.clockTicked(time) }
            }
            .store(in: &cancellables)
        engine.clock.$bufferedPosition
            .receive(on: DispatchQueue.main)
            .sink { [weak self] buffered in
                MainActor.assumeIsolated { self?.bufferedChanged(buffered) }
            }
            .store(in: &cancellables)
        engine.diagnostics.$liveTelemetry
            .receive(on: DispatchQueue.main)
            .sink { [weak self] telemetry in
                MainActor.assumeIsolated { self?.telemetryTicked(telemetry) }
            }
            .store(in: &cancellables)
    }

    /// Takes one 1 Hz telemetry tick of the engine's source-reader byte total
    /// (`demuxerBytesFetched`, the origin-side count for both routes), with the
    /// device's own receive count for the same moment. The interval is the
    /// wall time since the previous tick, so a late tick is charged its real
    /// span and a gap over the meter's limit stays out.
    private func telemetryTicked(_ telemetry: LiveTelemetry?) {
        guard loadedStartPosition != nil, let telemetry else { return }
        let now = nowSeconds()
        let nowMilliseconds = Int(now * 1000)
        let deviceBytes = interfaceCounter.read()
        readMeter.note(
            totalBytes: telemetry.demuxerBytesFetched,
            atMilliseconds: nowMilliseconds,
            deviceBytes: deviceBytes)
    }

    /// The plan's measured throughput: bytes received over the time spent
    /// receiving, once that reaches one second. Nil below 100 kbps, or when
    /// nothing has been measured. Never the media's bitrate.
    func measuredThroughputKbps() -> Int? {
        guard loadedStartPosition != nil else { return nil }
        return readMeter.throughputKbps
    }

    /// What the link delivered while the plan's media arrived, including any
    /// other reader of the source that shared the link: the evidence that a
    /// slow-looking plan is the link's fault rather than a reader's share. Nil
    /// when the device counter could not be read.
    func linkThroughputKbps() -> Int? {
        guard loadedStartPosition != nil else { return nil }
        return readMeter.linkThroughputKbps
    }

    func resetHeadroomMeter() {
        readMeter.resetRecovery()
    }

    /// Conservative post-stall headroom over the clean window: 40 % of the
    /// measured link rate while bytes arrived, once `cleanPlayedMs` reaches
    /// two minutes, as the contract requires.
    func headroomKbps(cleanPlayedMs: Int) -> Int? {
        guard cleanPlayedMs >= 120_000, loadedStartPosition != nil else { return nil }
        guard let rate = readMeter.headroomKbps else { return nil }
        return Self.reportableRate(kbps: (rate * 2) / 5)
    }

    private static func reportableRate(kbps: Int) -> Int? {
        UpstreamReadMeter.reportable(kbps: Int64(kbps))
    }

    /// One seek lifecycle statement from the engine, mapped to the shared
    /// event vocabulary. A superseded seek never reports a landing; a stalled
    /// seek's late landing (same id) still does.
    private func seekEventChanged(_ event: SeekEvent) {
        guard loadedStartPosition != nil else { return }
        switch event.outcome {
        case .began:
            activeSeekID = event.id
            emit(.seeking)
        case .landed(let rendered):
            // A stalled seek may still land later under its id; if a newer
            // seek is in flight, this late landing belongs to the old target
            // and must not drag the newer seek's position back.
            guard activeSeekID == event.id else { return }
            activeSeekID = nil
            if rendered.isFinite { emit(.position(rendered)) }
            emit(.seeked)
        case .stalled:
            guard activeSeekID == event.id else { return }
            emit(.rebuffering(reason: nil))
        case .superseded:
            if activeSeekID == event.id { activeSeekID = nil }
        case .rejected:
            guard activeSeekID == nil else { return }
            emit(.seeked)
            if let time = engine?.clock.currentTime, time.isFinite { emit(.position(time)) }
        }
    }

    private func stateChanged(_ state: PlaybackState) {
        guard loadedStartPosition != nil else { return }
        switch state {
        case .playing:
            emit(.playing)
        case .paused:
            emit(.paused)
        case .ended:
            emit(.ended)
        case .seeking:
            break
        case .error(let message):
            // `load()` also throws; count the failure once per load.
            guard !failedForCurrentLoad else { return }
            failedForCurrentLoad = true
            let fault: EngineFault = hasShownFrame ? .lostStream : .failedToLoad
            emit(.failed(fault, beforeFirstFrame: !hasShownFrame, message: message))
        case .idle, .loading:
            break
        }
    }

    private func firstFrameChanged(_ ready: Bool) {
        guard loadedStartPosition != nil, ready else { return }
        if !hasShownFrame {
            failedForCurrentLoad = false
            emit(.firstFrame)
        }
    }

    private func clockTicked(_ time: Double) {
        guard loadedStartPosition != nil, time.isFinite else { return }
        // The clock ticks about 10 Hz; the engine protocol's consumers
        // (progress, scrubber, stall accounting) are driven at the same 0.25 s
        // cadence the AVFoundation engine's periodic observer uses.
        if abs(time - lastEmittedPosition) < 0.25 { return }
        lastEmittedPosition = time
        emit(.position(time))
    }

    private func bufferedChanged(_ buffered: Double) {
        guard loadedStartPosition != nil, buffered.isFinite else { return }
        let ahead = max(0, buffered - (engine?.clock.currentTime ?? 0))
        emit(.bufferLevel(aheadSeconds: ahead, isEmpty: ahead < 0.05))
    }

    // MARK: - Loading

    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        guard let engine else {
            throw EngineLoadError.itemFailed(L10n.string("The Aether playback engine is unavailable."))
        }
        // A previous load is superseded, not stopped abruptly mid-flight: the
        // engine cancels the older `load()` with CancellationError.
        generation &+= 1
        let loadGeneration = generation
        delayTask?.cancel()
        resetPictureFit()
        onSettings?(nil)
        embeddedIndex = nil
        loadedStartPosition = nil
        failedForCurrentLoad = false
        lock.lock()
        hasShownFirstFrame = false
        lock.unlock()
        lastEmittedPosition = -1
        activeSeekID = nil
        readMeter = UpstreamReadMeter()
        emit(.preparing)

        var options = LoadOptions()
        if plan.delivery.isHLS {
            options.nativeRemoteHLS = true
            options.progressiveSegmentDelivery = false
        } else {
            configureOriginal(&options, plan: plan)
        }
        options.httpHeaders = plan.stream.headers
        options.autoplay = false
        engine.maximumSubtitleOffsetSeconds = 30
        let start = max(0, plan.timeline.playerStartSeconds)
        do {
            if !plan.delivery.isHLS, Self.shouldPrewarm(container: plan.source?.container ?? plan.stream.container, url: mediaURL) {
                await Self.warmOpeningBytes(url: mediaURL, headers: plan.stream.headers)
                try Task.checkCancellation()
                guard loadGeneration == generation else { throw CancellationError() }
            }
            loadedStartPosition = start
            _ = try await engine.load(url: mediaURL, startPosition: start, options: options)
            guard loadGeneration == generation else { throw CancellationError() }
            // AAC labelled as private data (PMT type 0x06) can produce a
            // perfectly good picture without any playable audio. Reject it
            // before autoplay so Silo can remux or transcode the track.
            if plan.delivery == .originalHTTP,
               Self.isBluRayTransport(plan.source?.container ?? plan.stream.container ?? ""),
               engine.audioTracks.isEmpty || engine.audioDelivery == .droppedNoPipeline {
                throw EngineLoadError.itemFailed(nil)
            }
            if !plan.delivery.isHLS, mixToStereo, engine.audioShapingState != .applied,
               (plan.effectiveRecipe?.audioChannels ?? 0) > 2 {
                // A bypassed audio pipeline cannot honour the stereo preference.
                // Let normal route recovery request a server-prepared stream.
                throw EngineLoadError.itemFailed(nil)
            }
            publishSettings()
            emit(.ready)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard loadGeneration == generation else { throw error }
            loadedStartPosition = nil
            PlaybackLog.engineLoadFailed(error)
            if !failedForCurrentLoad {
                failedForCurrentLoad = true
                emit(.failed(.failedToLoad, beforeFirstFrame: !hasShownFrame,
                             message: (error as? LocalizedError)?.errorDescription ?? String(describing: error)))
            }
            throw error
        }
    }

    private func configureOriginal(_ options: inout LoadOptions, plan: PlaybackPlan) {
        // Aether's media playlist path lets AVFoundation map PQ/HLG to
        // the current output without requiring an HDR display mode switch.
        if plan.decisionReason == "client_managed_dynamic_range" {
            options.matchContentEnabled = false
        }
        if plan.localHDRPlayback == .baseLayer {
            options.dolbyVisionHandling = .baseLayerOnly
        }
        if mixToStereo { options.audioShaping.maxChannels = 2 }
        options.audioShaping.dialogueGainDB = settings.dialogueEnhanced ? 6 : 0
        options.audioDelaySeconds = settings.audioDelay
        // Silo supplies an audio ordinal, not the absolute FFmpeg stream ID.
        // Prefer its language during Aether's single probe, then reconcile the
        // exact ordinal after loading (including duplicate-language tracks).
        if plan.selectedTracks.audio != nil, let language = watch?.audioLanguage(for: plan),
           !language.isEmpty, language.lowercased() != "und" {
            options.preferredAudioLanguages = [language]
        }
        options.prepareNativeSubtitles = plan.subtitle.embedded != nil
            || plan.subtitle.inventory.contains(where: \.isNativelySelectable)
        // A bounded forward window helps intermittent origins. Limit retained
        // history independently from the working window and reserve disk space.
        options.forwardBufferSegments = 15
        options.sessionCacheByteBudget = 512 * 1024 * 1024
        options.sessionCacheFreeReserveBytes = 1024 * 1024 * 1024
    }

    // Silo only issues the signed URL at start. MP4-family files can need
    // a separate tail read for moov. Keep this optimisation tightly bounded
    // and let the real load own the long wait for a sleeping origin.
    nonisolated static func shouldPrewarm(container: String?, url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && ["mp4", "mov", "m4v"].contains(container?.lowercased() ?? "")
    }

    private nonisolated static func warmOpeningBytes(url: URL, headers: [String: String]) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                _ = await AetherEngine.prewarm(url: url, httpHeaders: headers, byteBudget: 256 * 1024)
            }
            group.addTask { try? await Task.sleep(for: .milliseconds(350)) }
            _ = await group.next()
            group.cancelAll()
        }
    }

    // MARK: - Transport

    func prepareStart(at seconds: Double) async throws {
        // load(startPosition:) already positioned the demuxer. Seeking again
        // while the clock is still zero can discard the newly primed queues.
        guard let engine else { throw CancellationError() }
        let current = generation
        // Some hosts only fill their queues once playing. Bound the wait.
        for _ in 0..<20 {
            guard current == generation else { throw CancellationError() }
            let ahead = engine.clock.bufferedPosition - max(seconds, engine.clock.currentTime)
            if ahead >= 2 { return }
            // Software hosts prime a paused frame, then fill only when
            // playing. The backdrop stays up until the clock advances.
            if engine.videoRoute == .software && engine.hasFirstFrameReadyForDisplay { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard current == generation else { throw CancellationError() }
    }

    func seek(toPlayerPosition seconds: Double, tolerance: Double) async {
        guard let engine, loadedStartPosition != nil else { return }
        let target = max(0, seconds)
        // The engine publishes the seek's lifecycle on `seekEvents`: `.began`
        // becomes `.seeking`, `.landed` becomes `.position` + `.seeked`, and a
        // superseded or stalled seek never claims a landing. The engine's
        // `seek(to:)` returns when the seek lands, stalls or is superseded;
        // the events carry the result, including where a tolerant seek landed.
        await engine.seek(to: target, tolerance: tolerance)
    }

    func play() {
        engine?.play()
    }

    func pause() {
        engine?.pause()
    }

    func setVolume(_ volume: Float) {
        // AetherEngine routes `volume` to the active host and remembers it so
        // hosts built for a new load start at the same level.
        engine?.volume = min(max(volume, 0), 1)
    }

    func setRate(_ rate: Float) {
        // AetherEngine clamps to its own cap (2× for video), remembers the rate
        // for hosts it rebuilds on a reload, and seeds the next `play()` when
        // paused — the same stickiness the engine's volume already has.
        engine?.setRate(rate)
    }

    func currentPlayerPosition() -> Double {
        guard let engine, loadedStartPosition != nil else { return 0 }
        let time = engine.clock.currentTime
        return time.isFinite ? time : 0
    }

    // MARK: - Tracks

    /// Use absolute FFmpeg IDs only. Silo's combined subtitle ordinal
    /// includes external files and cannot identify an embedded stream.
    func activateEmbeddedSubtitle(_ index: Int) -> Bool {
        guard let engine, index >= 0,
              engine.subtitleTracks.filter({ $0.id == index }).count == 1 else { return false }
        if embeddedIndex != index || engine.activeSubtitleTrackIndex != index {
            engine.selectSubtitleTrack(index: index)
        }
        guard engine.activeSubtitleTrackIndex == index else { return false }
        embeddedIndex = index
        return true
    }

    private(set) var embeddedIndex: Int?

    func clearEmbeddedSubtitle() {
        guard embeddedIndex != nil else { return }
        embeddedIndex = nil
        engine?.clearSubtitle()
    }

    func selectSubtitle(_ track: SubtitleTrack?) async {
        if let track, track.isNativelySelectable, let index = track.streamIndex {
            _ = activateEmbeddedSubtitle(index)
        } else {
            clearEmbeddedSubtitle()
        }
    }

    /// Aether timestamps cues against the displayed frame's source PTS.
    /// Reuse Astrid's caption and bitmap layers, including during seeks.
    func renderEmbeddedSubtitle(on model: PlayerModel, offset: Double) {
        guard let engine, let embeddedIndex, engine.activeSubtitleTrackIndex == embeddedIndex else {
            model.update(subtitleCue: nil)
            model.pgsFrame = nil
            return
        }
        let time = engine.sourceTime - offset
        let active = engine.subtitleCues.filter { $0.startTime <= time && time < $0.endTime }
        let lines = active.compactMap(\.text)
        model.update(subtitleCue: lines.isEmpty ? nil : lines.joined(separator: "\n"))
        let images = active.compactMap { cue -> SubtitleImage? in
            if case .image(let image) = cue.body { return image }
            return nil
        }
        guard let first = images.first else {
            if model.pgsFrame != nil { model.pgsFrame = nil }
            return
        }
        let size = first.canvasSize.width > 0 && first.canvasSize.height > 0
            ? first.canvasSize : CGSize(width: 1920, height: 1080)
        model.pgsFrame = PGSTimeline.Frame(size: size, layers: images.map {
            PGSTimeline.ImageLayer(image: $0.cgImage, frame: $0.position.applying(
                CGAffineTransform(scaleX: size.width, y: size.height)))
        })
    }

    func selectAudio(_ track: TrackIdentity?) async {
        guard let engine, let track else { return }
        let tracks = engine.audioTracks
        guard tracks.indices.contains(track.index) else { return }
        // AetherEngine addresses tracks by their FFmpeg stream id, while the
        // plan's index is the source's audio ordinal (array position).
        engine.selectAudioTrack(index: tracks[track.index].id)
    }

    func audioTrackOptions() async -> [AudioTrackOption] {
        guard let engine else { return [] }
        let active = engine.activeAudioTrackIndex
        return engine.audioTracks.enumerated().map { position, info in
            AudioTrackOption(
                index: position,
                id: info.id.description,
                name: info.name,
                language: info.language,
                isSelected: info.id == active,
                isAuxiliary: info.isVisualImpaired || AudioTrackOption.nameLooksAuxiliary(info.name))
        }
    }

    // MARK: - Teardown

    /// Stops the engine's session. Called when the router switches to the
    /// AVFoundation engine or the player closes.
    func unload() {
        delayTask?.cancel()
        resetPictureFit()
        onSettings?(nil)
        embeddedIndex = nil
        generation &+= 1
        loadedStartPosition = nil
        activeSeekID = nil
        readMeter = UpstreamReadMeter()
        lock.lock()
        hasShownFirstFrame = false
        lock.unlock()
        engine?.stop()
    }
}
