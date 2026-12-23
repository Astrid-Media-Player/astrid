//
//  PlayerSession.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation
import Observation

/// One playback from start to stop: wires facts to the model, drives recovery,
/// and ends the server session when the window goes away.
///
/// The session is where the coordinator's recovery policy is *executed*: the
/// policy decides what a fault means; this type performs it — a reconnect
/// cycle with backoff, a `failure_recovery` replan, a seek reanchor, a fresh
/// attempt after the session is gone, or leaving with a notice.
@MainActor
final class PlayerSession {
    let model: PlayerModel
    let engine: PlaybackEngineRouter
    let coordinator: PlaybackCoordinator
    let nowPlaying: PlayerNowPlaying
    let installationID: String
    /// The plan's client capabilities, repeated on every replan so a change is
    /// negotiated against what this Mac really is.
    var capabilities: ClientCapabilities
    var playbackContext: ClientPlaybackContext
    /// The features negotiated at start; a replan repeats them unchanged
    /// because most are attempt-sticky (protocol §6).
    var clientFeatures: [String]
    /// The session's current quality preference (`auto` unless the viewer
    /// pinned a rung). Sent on every replan so the server keeps it rather than
    /// reverting to auto.
    var qualityPreference = "auto"
    /// Whether the original start omitted `quality_preference`, leaving the
    /// profile's saved quality in force. A viewer choice, restore or automatic
    /// lowering makes the preference explicit.
    var qualityPreferenceOmitted = false
    /// A quality choice made while no plan exists (a fresh start is in flight),
    /// applied as a `quality_change` once that plan is adopted.
    var pendingQualityChange: PendingQualityChange?
    /// The step-down estimate of a buffering lowering, kept for the rest of
    /// the attempt and sent on later replans without a source until a quality
    /// change, a Restore or a new start (design doc "Later replans after a
    /// lowering"). The server plans under it and records nothing from it.
    var keptEstimateKbps: Int?
    /// The connection state last read for this device, for diagnostics and
    /// the learned-limit notice. Nil until read.
    var connection: PlaybackConnection?
    /// Summaries in flight (plan_summary route events), awaited briefly before a
    /// connection read or a fresh start so the server plans from the latest
    /// throughput and recovery evidence.
    var summaryTasks: [Task<Void, Never>] = []
    /// How many `plan_summary` posts are still in flight.
    var pendingSummaries = 0
    /// Increments each time a plan is adopted into the session, so a plan's
    /// summary is posted once even when the same plan id is adopted again.
    var planAdoption: UInt64 = 0
    /// The adoption whose `plan_summary` was already posted.
    var lastSummarizedAdoption: UInt64 = 0
    /// The server's advertised features, gating optional diagnostics.
    var serverFeatures: Set<String>

    /// Minted once, so a retried stop replays the same receipt (§2.6). The
    /// server requires a canonical (lowercase) UUID (`stop_id`), so the
    /// Foundation uppercase spelling is not accepted.
    let stopID = UUID().uuidString.lowercased()
    var progress: PlaybackProgressReporter
    var heartbeat: Task<Void, Never>?
    /// Serialises replans: one in flight at a time, the newest intent queued.
    var controlTask: Task<Void, Never>?
    var replanTask: Task<Void, Never>?
    var queuedReplan: ReplanIntent?
    var subtitlePreferenceTask: Task<Void, Never>?
    /// The output context of the last `output_change` replan sent for the
    /// current plan, so a burst of screen-change notifications (one display
    /// move fires several, and entering full screen measures the output again
    /// mid-animation) cannot queue duplicate replans with the same context.
    /// A refresh refused by the server is cleared so a later move can retry.
    var lastOutputChangeContext: OutputContext?
    /// The reconnect cycle, when one is running.
    var reconnectTask: Task<Void, Never>?
    /// Identifies the current reconnect cycle, so a cancelled cycle's deferred
    /// cleanup never resets the state of the cycle that replaced it.
    var reconnectGeneration: UInt64 = 0
    var reconnectAttempts = 0
    var reconnectStartedAt: Double?
    /// The latest user seek target while a server-anchored seek is pending.
    var pendingSeekSourcePosition: Double?
    /// A seek the viewer asked for, on source time: where the playhead was
    /// when it was asked (`origin`) and where it should land (`target`).
    ///
    /// Ticks closer to the origin than to the target are pre-seek drainage
    /// from the player and are ignored, exactly as the official macOS player
    /// filters them, so the scrubber does not snap back while the seek is in
    /// flight. Cleared by a tick that passed the midpoint, by the engine's
    /// landed event, by a new plan, and by a bounded timeout if the seek never
    /// reports anything.
    var seekFilter: (origin: Double, target: Double)?
    var seekFilterTask: Task<Void, Never>?
    /// The viewer's remembered volume and mute state.
    var volumeStore = PlayerVolumeStore()
    /// The viewer's remembered playback speed.
    var speedStore = PlayerSpeedStore()
    var started = false
    var onServerNotice: ((PlayerServerNotice) -> Void)?
    var onPausedTimeout: ((Double, TitleTrackChoice?) -> Void)?
    var finished = false
    var startup = PlaybackStartup()
    var startupTask: Task<Void, Never>?
    var attemptTask: Task<Void, Never>?
    /// The transport this session started with, for intents and progress.
    let transport: PlaybackTransport
    /// What this plan did, for the buffering evidence the server records.
    var accounting = PlaybackStallAccounting(planStartedAt: 0)
    /// When this viewing was requested, for `first_frame_ms`.
    let requestStartedAt = nowSeconds()
    /// The parse of the subtitle document currently drawn by the overlay.
    var subtitleTimeline = SubtitleTimeline()
    var subtitleLoadTask: Task<Void, Never>?
    var styledRenderer: StyledSubtitleRenderer?
    var styledTask: Task<Void, Never>?
    var pgsTimeline: PGSTimeline?
    var pgsIndex: Int?
    var pgsRenderTask: Task<Void, Never>?
    var episodeAudioStore: EpisodeAudioStore?
    var subtitleDelayStore: SubtitleDelayStore?
    /// The viewer's subtitle delay for this item, in seconds: positive
    /// values show cues later, negative earlier. Applied to the overlay's
    /// cue lookup only (sidecar, converted, downloaded and uploaded text);
    /// native AVPlayer tracks follow the system renderer and cannot be
    /// retimed here.
    var subtitleDelaySeconds: Double = 0
    /// Effective profile/device offset, separate from the per-item stepper.
    var subtitleSyncSeconds: Double = 0
    /// Identity of the subtitle artifact fetch in flight, so a slower older
    /// fetch cannot replace a newer selection's cues.
    var subtitleFetchID: UInt64 = 0
    /// Whether the current plan's subtitle decision is drawn by the overlay.
    var overlaySubtitleActive = false
    /// The plan's first frame has been reported for the current plan.
    var reportedFirstFrame = false
    /// Whether the reconnect cycle adopted a plan already (one cycle per outage).
    var reconnecting = false
    /// Whether the stream itself was lost and the session returned from `fail`
    /// with the player left open. The plan is kept and the next reconnection
    /// re-acquires it through the documented `start` path (a fresh attempt at
    /// the last confirmed position) instead of restarting from the beginning.
    var playbackReacquired = false
    /// Set while a local seek is settling, so a brief `waitingToPlay` is
    /// reported as seeking rather than rebuffering.
    var seeking = false
    /// Whether the engine has emitted a frame for the current plan.
    var shownFirstFrame = false
    /// Keeps the display (and the Mac) awake while video plays, released as
    /// soon as it pauses or stops so a paused title does not hold the screen on.
    var activityToken: NSObjectProtocol?
    /// Whether a subtitle refusal has already been retried with subtitles off.
    var forceSubtitlesOff = false
    /// The start request the session was opened with, kept so a fresh attempt
    /// reuses the same file, profile and negotiation.
    var originalRequest: StartRequest?
    /// The measured probe behind the start request, refreshed on display
    /// changes, so a fresh attempt can rebuild the negotiation for the server
    /// it reaches now.
    var capabilityProbe: PlaybackCapabilityProbe?
    /// The artifact most recently fetched (or being fetched), so adopting a
    /// replan that names the same sidecar does not re-download it.
    var loadedSubtitleKey: String?
    /// The artwork the system Now Playing panel publishes for this playback.
    var playbackArtwork: PlaybackArtwork?
    /// How the overlay's subtitle artifact fetch is going, so the subtitle
    /// browser can confirm the cues actually loaded before it reports the
    /// subtitle as active.
    var subtitleArtifactLoadState: SubtitleArtifactLoadState = .idle
    /// The profile scope playback started with, used by the subtitle browser
    /// for its provider reads and downloads.
    var originalScope: ProfileScope?
    /// The watch state the playback was prepared from: the subtitle browser's
    /// title, year, series and episode come from Silo's own metadata.
    var originalWatch: WatchState?
    /// The playing file's path (or name), when the watch state exposed it to
    /// this viewer; the subtitle browser's search field shows this raw path.
    var originalFilePath: String?
    /// The acting profile's preferred subtitle language
    /// (`playback.subtitle_language`); the subtitle browser's default language.
    var originalPreferredSubtitleLanguage: String?
    /// Consumed on the first playable plan, never on a seek or quality change.
    var titleTracks: TitleTrackChoice?
    var initialSubtitlePreference: InitialSubtitlePreference?
    /// The Silo subtitle provider client (search, download, provider status).
    var downloadedSubtitleKeys: [String: Set<String>] = [:]
    var subtitleClient: any SubtitleBrowsing = SubtitleBrowseClient()
    /// The scope `subtitleBrowseScope()` answers when a session has no
    /// `originalScope` and no `PlaybackAPIClient` transport (tests).
    var subtitleClientScopeFallback: ProfileScope?
    /// True while one subtitle retrieval (download or upload) is adding a
    /// track: a second one is refused so duplicate activations cannot race
    /// each other into the same plan.
    var isSubtitleOperationInFlight = false
    /// Whether the server answered the subtitle provider probe as a missing
    /// route (404/501): the operations do not exist on this server.
    var subtitleProvidersUnsupported = false
    /// The preferred version's selectable audio tracks, threaded from
    /// `getWatchState` through `PlaybackRequest`. A remux/transcode plan names
    /// only the selected track, so the audio menu is built from this list.
    var watchAudioTracks: [WatchAudioTrack] = []
    /// The zero-based index into `watchAudioTracks` of the track playback
    /// picks, when the server named one.
    var watchEffectiveAudioTrackIndex: Int?
    /// Loads the item playing next from Silo's data, when the stage supplied
    /// it: the loader and the playback request it resolves for. The lookup
    /// runs once per playback, off the playback path.
    var playingNext: (loader: PlayingNextLoader, request: PlaybackRequest)?
    /// Streamed playback progress mirrored into the local offline progress row.
    var onProgressSample: (@MainActor (Double, Double) -> Void)?
    /// The next-item lookup in flight, cancelled when the session finishes.
    var playingNextTask: Task<Void, Never>?
    var countdownTask: Task<Void, Never>?
    /// The step-down the buffering prompt ("Playback keeps buffering") is
    /// asking about, until the viewer answers or the prompt's timer runs out.
    var pendingBufferingLowering: PlaybackStallAccounting.Lowering?
    /// The prompt's timer.
    var bufferingPromptTask: Task<Void, Never>?
    /// The viewer chose "Keep quality" (or "Restore quality") for the title at
    /// its current quality: no prompt or lowering again until quality changes.
    var bufferingQualityAnswered = false
    /// After the prompt times out, the wall-clock time (reference seconds)
    /// before which it is not offered again (`REOFFER_MIN_MS` = 120 s).
    var bufferingReofferNotBefore: Double = 0

    init(
        model: PlayerModel,
        engine: PlaybackEngineRouter,
        coordinator: PlaybackCoordinator,
        nowPlaying: PlayerNowPlaying,
        installationID: String,
        transport: PlaybackTransport,
        capabilities: ClientCapabilities,
        playbackContext: ClientPlaybackContext,
        clientFeatures: [String] = [],
        serverFeatures: Set<String> = [],
        capabilityProbe: PlaybackCapabilityProbe? = nil
    ) {
        self.model = model
        self.engine = engine
        self.coordinator = coordinator
        self.nowPlaying = nowPlaying
        self.installationID = installationID
        self.transport = transport
        self.capabilities = capabilities
        self.playbackContext = playbackContext
        self.clientFeatures = clientFeatures
        self.serverFeatures = serverFeatures
        self.capabilityProbe = capabilityProbe
        self.progress = PlaybackProgressReporter(installationID: installationID)
    }

    /// The advertised feature set in the shape the capability probe consumes.
    var serverCapabilityView: PlaybackCapabilities {
        PlaybackCapabilities(
            installationID: installationID, revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3], features: serverFeatures, deliveries: [])
    }

    /// Translates engine facts into what the window shows.
    func observeEngine() {
        let adapter = engine.aetherEngine
        adapter.onSettings = { [weak self] settings in
            guard let self, !self.finished else { return }
            self.model.localPlayback = self.engine.surface == .aether ? settings : nil
        }
        model.onDialogueEnhancement = { [weak adapter] in adapter?.setDialogueEnhanced($0) }
        model.onAudioDelaySteps = { [weak adapter] in adapter?.setDelaySteps($0) }
        model.onPictureFit = { [weak adapter] in adapter?.setPictureFit($0) }
        engine.aetherEngine.onStartupProgress = { [weak self] fraction in
            guard let self, !self.finished, !self.model.hasVideo, self.engine.surface == .aether else { return }
            self.model.startupFraction = fraction
        }
        engine.observe { [weak self] event in
            MainActor.assumeIsolated { self?.apply(event) }
        }
    }

    /// Applies one engine fact. The switch only groups events; each group has
    /// its own handler so no single function carries the whole state machine.
    func apply(_ event: PlaybackEngineEvent) {
        guard !finished, model.stage != .ended else { return }
        if case .failed = model.stage { return }
        switch event {
        case .preparing, .ready, .firstFrame, .playing, .paused, .resumed:
            applyTransportEvent(event)
        case .buffering, .rebuffering, .stalled, .bufferLevel, .position:
            applyMediaEvent(event)
        case .seeking, .seeked, .ended, .failed, .subtitleSelection:
            applyLifecycleEvent(event)
        }
    }

    private func applyTransportEvent(_ event: PlaybackEngineEvent) {
        switch event {
        case .preparing: applyPreparing()
        case .ready: applyReady()
        case .firstFrame: applyFirstFrame()
        case .playing: applyPlaying()
        case .paused: applyPaused()
        case .resumed:
            seeking = false
            guard model.hasVideo else { return }
            model.update(stage: model.wantsToPlay ? .playing : .paused)
            notePlaybackRunning()
            syncControlsVisibility()
        default: break
        }
    }

    private func applyMediaEvent(_ event: PlaybackEngineEvent) {
        switch event {
        case .buffering(let reason): applyBuffering(reason: reason, rebuffering: false)
        case .rebuffering(let reason): applyBuffering(reason: reason, rebuffering: true)
        case .stalled: applyStalled()
        case .bufferLevel(let ahead, _):
            model.update(bufferedAheadSeconds: ahead)
            accounting.bufferChanged(at: nowSeconds(), aheadSeconds: ahead,
                                     onSoftwareRoute: engine.isOnSoftwareDecodeRoute)
            syncHeadroomMeterWithAccounting()
        case .position(let seconds): applyPeriodicPosition(seconds)
        default: break
        }
    }

    private func applyLifecycleEvent(_ event: PlaybackEngineEvent) {
        switch event {
        case .seeking: applySeeking()
        case .seeked: applySeeked()
        case .ended: handleEndOfMedia()
        case .failed(let fault, let beforeFirstFrame, let message):
            handleEngineFault(fault, message: message, beforeFirstFrame: beforeFirstFrame)
        case .subtitleSelection(let track): applySubtitleSelectionFromEngine(track)
        default: break
        }
    }

    private func applyPreparing() {
        if !reconnecting { model.update(stage: .preparing) }
        syncControlsVisibility()
    }

    private func applyReady() {
        coordinator.noteLoading()
        PlaybackLog.planReady()
        if model.stage == .preparing { model.update(stage: .ready) }
        syncControlsVisibility()
        Task { [weak self] in
            guard let self, let plan = self.coordinator.currentPlan else { return }
            await self.applyAudioTracks(for: plan)
        }
    }

    private func applyFirstFrame() {
        shownFirstFrame = true
        confirmStartup(at: engine.currentPlayerPosition())
    }

    private func applyPlaying() {
        guard model.hasVideo else { return }
        coordinator.noteFirstFrame()
        // The player is running again: any seek that was settling has settled
        // (or the engine superseded it and carried on).
        seeking = false
        clearSeekFilter()
        model.update(isPlaying: true)
        if model.wantsToPlay {
            model.update(stage: .playing)
        }
        acquireDisplaySleepAssertion()
        notePlaybackRunning()
        syncControlsVisibility()
    }

    private func applyPaused() {
        model.update(isPlaying: false)
        seeking = false
        // A pause is not a stall: its buffering is the viewer's doing.
        accounting.paused(at: nowSeconds())
        syncHeadroomMeterWithAccounting()
        releaseDisplaySleepAssertion()
        if !model.wantsToPlay {
            model.update(stage: .paused)
        }
        syncControlsVisibility()
    }

    private func applyBuffering(reason: String?, rebuffering: Bool) {
        // A seek's wait belongs to the seek: a brief `waitingToPlay` while a
        // seek lands is not a stall, and a seek that took long enough to be
        // rebuffering has landed (its optimistic clock is the truth now).
        if seeking {
            guard rebuffering else { return }
            seeking = false
            clearSeekFilter()
        }
        if rebuffering || model.wantsToPlay {
            model.update(stage: rebuffering ? .rebuffering : .buffering)
            noteWaitingForMedia()
        }
        PlaybackLog.engineWait(reason: reason, rebuffering: rebuffering)
        syncControlsVisibility()
    }

    private func applyStalled() {
        guard !seeking else { return }
        model.update(stage: .rebuffering)
        noteWaitingForMedia()
        PlaybackLog.engineStalled()
        syncControlsVisibility()
    }

    private func applyPeriodicPosition(_ seconds: Double) {
        // The coordinator needs the player's clock for progress, and the
        // engine cannot be asked synchronously across the actor boundary.
        guard let source = sourcePosition(forPlayerSeconds: seconds) else { return }
        // Pre-seek drainage: a tick still closer to where the seek started than
        // to the requested target is the player catching up, not the new
        // position. The official macOS player filters ticks the same way.
        if let filter = seekFilter {
            if Self.isStaleSeekTick(source, origin: filter.origin, target: filter.target) {
                return
            }
            // The playhead crossed the midpoint toward the requested target:
            // the seek landed and ticks are the truth again.
            clearSeekFilter()
            seeking = false
        }
        confirmStartup(at: seconds)
        coordinator.notePlayerPosition(seconds)
        applyPosition(seconds)
    }

    private func applySeeking() {
        seeking = true
        accounting.seekBegan(at: nowSeconds())
        syncHeadroomMeterWithAccounting()
        if model.wantsToPlay, model.stage != .rebuffering {
            model.update(stage: .seeking)
        }
        syncControlsVisibility()
    }

    private func applySeeked() {
        accounting.allowMediaToSettle(at: nowSeconds())
        seeking = false
        clearSeekFilter()
        if model.wantsToPlay, model.isPlaying {
            model.update(stage: .playing)
        }
        // A remembered seek target is cleared once the seek lands.
        pendingSeekSourcePosition = nil
        syncControlsVisibility()
    }

    private func applySubtitleSelectionFromEngine(_ track: SubtitleTrack?) {
        // The menu shows what the player selected, which may differ from the
        // plan's request when the server fell back (§8).
        if !overlaySubtitleActive {
            model.update(selectedSubtitle: track)
        }
    }

    /// The window shows source time, which is what the plan's timeline is
    /// anchored to (§5), so the scrubber does not drift by the plan's offset.
    func applyPosition(_ playerSeconds: Double) {
        let source = coordinator.sourcePosition() ?? playerSeconds
        model.update(positionSeconds: source)
        nowPlaying.update(positionSeconds: source, isPlaying: model.isPlaying, rate: model.speed)
        notePlaybackTick(position: source, playing: model.isPlaying)
        updateSubtitleCue(at: source)
        evaluatePlayingNext(at: source)
    }

}

nonisolated struct PendingQualityChange: Equatable, Sendable {
    let preference: String
    let learnedLimit: String?
}

/// The state of the overlay's subtitle document fetch.
nonisolated enum SubtitleArtifactLoadState: Equatable, Sendable {
    case idle
    case loading(url: String)
    /// The document parsed; `cues` is how many timed cues it carries.
    case loaded(url: String, cues: Int)
    case failed(url: String)
}

/// Wall-clock seconds on the reference date, the clock the stall accounting
/// and backoff arithmetic already use.
nonisolated func nowSeconds() -> Double { Date().timeIntervalSinceReferenceDate }
