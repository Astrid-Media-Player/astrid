//
//  PlaybackStage.swift
//  Astrid
//

import AetherEngine
import AppKit
import AVFoundation
import Observation
import SwiftData
import SwiftUI

/// The main window can show full playback or a floating mini player.
nonisolated enum PlaybackStageMode: Equatable, Sendable {
    case hidden
    case full
    case mini
}

/// Owns the player’s presence in the window and the one live session.
@MainActor
@Observable
final class PlaybackStage {
    let phoneRemote = PhoneRemote()
    @ObservationIgnored var playbackContainer: ModelContainer?
    private(set) var mode: PlaybackStageMode = .hidden
    /// The live session, while one plays.
    @ObservationIgnored private(set) var session: PlayerSession?
    /// The model the player UI observes.
    private(set) var model: PlayerModel?
    /// The request behind the current (or last) playback: the item, its
    /// episode numbering and the automatic-continuation queue.
    private(set) var currentRequest: PlaybackRequest?
    var serverNotice: PlayerServerNotice?
    var pausedTimeoutPrompt: ResumePrompt?
    /// Bumped when playback ends or stops, so a page on screen re-reads the
    /// profile's playback state (the Play label and episode progress).
    private(set) var stateRevision = 0
    /// Called when an item plays to its end, before the session is stopped.
    /// The shell decides whether the queue continues to the next episode.
    @ObservationIgnored var onItemEnded: ((PlaybackRequest) -> Void)?
    /// Called when the player returns from full view to browsing or stops, so
    /// the page underneath can refresh its playback state.
    @ObservationIgnored var onReturnedToBrowsing: ((PlaybackRequest?) -> Void)?
    /// Called once the stopped session's final sample has been persisted on the
    /// server (the `DELETE /playback/{session_id}` request settled, or there was
    /// no session to stop), with the request of the playback that stopped.
    /// Continue Watching is re-read from this point, never before: the page the
    /// viewer returned to read its watch state while the stop was still on its
    /// way.
    @ObservationIgnored var onSessionStopped: ((PlaybackRequest?) -> Void)?

    /// The player's layer, hosted by whichever view is on screen. It is one
    /// layer for the app: moving between full and mini re-parents it rather
    /// than restarting playback.
    let playerLayer = AVPlayerLayer()

    /// Which engine and surface the current plan uses: AVPlayer's layer for
    /// AVFoundation-playable media and HLS, or AetherEngine's own surface for
    /// the containers AVFoundation cannot demux (MKV/WebM/AVI/WMV/FLV/Ogg).
    private(set) var playerSurface: PlaybackEngineRouter.Surface = .avPlayer
    /// The AetherEngine driving the picture while `playerSurface == .aether`.
    /// nil until a load has chosen the Aether engine.
    @ObservationIgnored private(set) var aetherEngine: AetherEngine?
    /// The router between the two engines for the live session.
    @ObservationIgnored private(set) var engines: PlaybackEngineRouter?

    /// The window the player is hosted in, watched for a move to another
    /// display so the plan's output can be renegotiated.
    @ObservationIgnored private weak var hostWindow: NSWindow?
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    /// Picture in Picture for the app's one player layer (AVFoundation path).
    @ObservationIgnored private lazy var pictureInPicture = PictureInPictureController(layer: playerLayer)
    /// Picture in Picture for the AetherEngine surface.
    @ObservationIgnored private var aetherPictureInPicture: AetherPictureInPictureController?

    @ObservationIgnored var volumeStore = PlayerVolumeStore()

    var audibleVolume: Double {
        model?.audibleVolume ?? (volumeStore.isMuted ? 0 : volumeStore.volume)
    }

    func setVolume(_ volume: Double) {
        if let model {
            model.setVolume(volume)
        } else {
            volumeStore.save(volume: volume, isMuted: volume == 0 && volumeStore.isMuted)
        }
    }

    var isPlaying: Bool { model?.isPlaying ?? false }
    var title: String { model?.title ?? "" }
    var subtitle: String? { model?.subtitle }
    /// Whether the viewer dismissed the playing-next card for the current
    /// item: at the end of media it means "don't auto-play the next one".
    var isPlayingNextDismissed: Bool { model?.isPlayingNextDismissed ?? false }

    /// Whether the window shows the traditional title bar with the app's name:
    /// true while the full player is on screen and its controls and navigation
    /// are hidden, so the picture is not left without either chrome.
    var showsTitleBar: Bool {
        mode == .full && model?.controls.isShown == false
    }

    /// Cover browsing while capabilities, preferences and the route are resolved.
    /// The model itself identifies this request if Stop or another Play wins.
    func prepare(watch: WatchState, itemID: String, scope: ProfileScope? = nil) -> PlayerModel {
        stop()
        let loading = PlayerModel(title: watch.title, subtitle: watch.subtitleLine,
                                  itemID: itemID, backdropURL: watch.playerBackdropURL,
                                  artworkServer: scope.map(ArtworkServerContext.init(scope:)))
        loading.onStop = { [weak self] in self?.stop() }
        model = loading
        mode = .full
        return loading
    }

    /// Starts playback and shows the player over the content.
    func start(_ playback: PlaybackRequest, relativeTo window: NSWindow?, automaticStarts: Int = 0) async {
        stop()
        PlaybackTermination.shared.activeStage = self
        currentRequest = playback
        SubtitleAppearance.shared.apply(playback.subtitleAppearance)

        let router = PlaybackEngineRouter()
        router.aetherEngine.watch = playback.watch
        router.aetherEngine.mixToStereo = playback.mixesOriginalToStereo
        engines = router
        playerLayer.videoGravity = .resizeAspect
        // Match the display's scale, or the video is drawn at 1x on a Retina
        // screen and looks soft.
        playerLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        playerSurface = router.surface
        aetherEngine = router.aetherEngine.engine
        router.onSurfaceChange = { [weak self] surface in
            self?.handleSurfaceChange(surface)
        }
        let model = makeModel(for: playback)
        model.stillWatching.automaticStarts = automaticStarts
        if case .playNext = playback.endOfMediaAction(playingNextDismissed: false) {
            model.hasAutomaticContinuation = true
        }
        let session = makeSession(for: playback, model: model, router: router)
        session.onServerNotice = { [weak self] notice in self?.serverNotice = notice }
        session.onPausedTimeout = { [weak self, weak session] position, tracks in
            guard let self, self.session === session, let request = self.currentRequest else { return }
            self.stop()
            self.pausedTimeoutPrompt = ResumePrompt(
                itemID: request.itemID, scope: request.scope, watch: request.watch,
                position: position, queue: request.queue, tracks: tracks)
        }
        session.volumeStore = volumeStore
        self.model = model
        self.session = session
        mode = .full
        hostWindow = window
        configurePictureInPicture(for: model, router: router)
        observeScreenChanges(for: window)
        let task = Task { await session.begin(request: playback.startRequest) }
        session.attemptTask = task
        await task.value
    }

    /// Responds to a route change between the AVFoundation and Aether engines:
    /// picks up the new host engine, re-applies the viewer's volume to
    /// whichever engine is now playing, and refreshes Picture in Picture.
    private func handleSurfaceChange(_ surface: PlaybackEngineRouter.Surface) {
        playerLayer.player = surface == .avPlayer ? engines?.avEngine?.player : nil
        playerSurface = surface
        aetherEngine = engines?.aetherEngine.engine
        if let model {
            engines?.setVolume(model.effectiveVolume)
        }
        prepareAetherPictureInPictureIfNeeded()
        if surface == .avPlayer { prepareFallbackPictureInPicture() }
    }

    /// Builds the presentation model for a playback, wiring the intents the
    /// stage answers (play next, stop, end of media).
    private func makeModel(for playback: PlaybackRequest) -> PlayerModel {
        let model = PlayerModel(
            title: playback.title, subtitle: playback.subtitle,
            seriesTitle: playback.seriesTitle,
            nowPlayingSeriesTitle: playback.seriesTitle,
            year: playback.year,
            itemID: playback.itemID, seriesID: playback.seriesID,
            backdropURL: playback.backdropURL,
            artworkServer: ArtworkServerContext(scope: playback.scope))
        model.timeFormat = playback.timeFormat
        model.onPlayNext = { [weak self] in
            guard let self, let current = self.currentRequest else { return }
            self.advanceToPlayingNext(current)
        }
        model.onStop = { [weak self] in
            self?.stop()
        }
        model.onEnded = { [weak self] in
            guard let self else { return }
            self.stateRevision &+= 1
            if let request = self.currentRequest {
                guard self.model?.asksStillWatching != true else { return }
                self.onItemEnded?(request)
            }
        }
        return model
    }

    /// Builds the session for a playback against the engine router and carries
    /// over the request's watch context (audio tracks, scope, subtitles and
    /// the playing-next lookup).
    private func makeSession(
        for playback: PlaybackRequest,
        model: PlayerModel,
        router: PlaybackEngineRouter
    ) -> PlayerSession {
        let coordinator = PlaybackCoordinator(
            transport: playback.transport, engine: router,
            mediaBaseURL: playback.mediaBaseURL)
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator,
            nowPlaying: PlayerNowPlaying(),
            installationID: playback.installationID,
            transport: playback.transport,
            capabilities: playback.startRequest.capabilities,
            playbackContext: playback.startRequest.playbackContext,
            clientFeatures: playback.startRequest.clientFeatures,
            serverFeatures: playback.serverFeatures)
        session.watchAudioTracks = playback.audioTracks
        session.watchEffectiveAudioTrackIndex = playback.effectiveAudioTrackIndex
        session.originalScope = playback.scope
        session.originalWatch = playback.watch
        session.playbackArtwork = playback.artwork
        let preferredVersion = playback.watch.preferredVersion
        session.originalFilePath = preferredVersion?.filePath ?? preferredVersion?.fileName
        session.originalPreferredSubtitleLanguage = playback.preferredSubtitleLanguage
        session.titleTracks = playback.titleTracks
        session.initialSubtitlePreference = playback.initialSubtitlePreference
        session.subtitleSyncSeconds = playback.subtitleSyncSeconds
        if let playbackContainer {
            let store = SubtitleDelayStore(
                container: playbackContainer, server: playback.scope.baseURL.absoluteString,
                profile: playback.scope.profileID, item: playback.itemID)
            session.episodeAudioStore = EpisodeAudioStore(container: playbackContainer, scope: playback.scope, watch: playback.watch)
            session.subtitleDelayStore = store
            session.subtitleDelaySeconds = store.load()
            model.update(subtitleDelaySeconds: session.subtitleDelaySeconds, supportsDelay: false)
        }
        session.playingNext = (loader: PlayingNextLoader(reader: HomeClient()), request: playback)
        return session
    }

    /// The viewer asked to play the announced "playing next" item now: a fresh
    /// start for that item, with the rest of the continuation queue after it.
    func advanceToPlayingNext(_ current: PlaybackRequest) {
        guard let model, let next = model.playingNext?.id, next != current.itemID else { return }
        let remaining = Array(current.queue.dropFirst())
        let queue = remaining.isEmpty ? [next] : remaining
        Task { [weak self] in
            guard let self else { return }
            guard let scope = await self.profileScope?(), scope == current.scope else {
                if self.model === model { model.restorePlayingNext() }
                return
            }
            guard self.model === model else { return }
            do {
                let request = try await PlaybackStarter(client: HomeClient())
                    .prepare(itemID: next, scope: scope,
                             attemptID: UUID().uuidString,
                             startPosition: 0, queue: queue, container: playbackContainer)
                guard self.model === model else { return }
                await self.start(request, relativeTo: self.hostWindow)
            } catch {
                guard self.model === model else { return }
                model.restorePlayingNext()
            }
        }
    }

    /// Reads the profile scope for the playing-next continuation (the shell
    /// hands the same scope provider the rest of playback uses).
    @ObservationIgnored var profileScope: (@MainActor () async -> ProfileScope?)?

    /// Watches the host window for a move to another display. The plan's
    /// native HDR presentation is decided against the output, so a new display
    /// is renegotiated through an `output_change` replan rather than left on
    /// the old display's plan.
    private func observeScreenChanges(for window: NSWindow?) {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        guard let window else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let screen = self.hostWindow?.screen else { return }
                self.playerLayer.contentsScale = screen.backingScaleFactor
                self.session?.noteDisplayChanged(screen: screen)
            }
        }
    }

    /// Wires both engines' Picture in Picture controllers to the model and the
    /// toggle intent. AVFoundation's controller wraps the app's layer;
    /// Aether's is rebuilt per route by its own controller.
    private func configurePictureInPicture(for model: PlayerModel, router: PlaybackEngineRouter) {
        if let aether = router.aetherEngine.engine {
            let aetherPiP = AetherPictureInPictureController(engine: aether)
            aetherPiP.onChange = { [weak self] possible, active in
                guard let self, self.playerSurface == .aether else { return }
                self.model?.update(pictureInPicturePossible: possible, active: active)
            }
            aetherPictureInPicture = aetherPiP
        }
        model.onTogglePictureInPicture = { [weak self] in
            guard let self else { return }
            if self.playerSurface == .aether {
                self.aetherPictureInPicture?.toggle()
            } else {
                self.pictureInPicture.toggle()
            }
        }
    }

    private func prepareFallbackPictureInPicture() {
        pictureInPicture.onChange = { [weak self] possible, active in
            guard let self, self.playerSurface == .avPlayer else { return }
            self.model?.update(pictureInPicturePossible: possible, active: active)
        }
        pictureInPicture.prepare()
        // The layer is attached by SwiftUI shortly after the first render, so
        // the controller is re-prepared once that has happened.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard self?.playerLayer.player != nil else { return }
            self?.pictureInPicture.prepare()
        }
    }

    /// Sets up Aether's Picture in Picture once the engine has produced a
    /// layer or software PiP source, and updates the model's PiP state.
    private func prepareAetherPictureInPictureIfNeeded() {
        guard playerSurface == .aether else {
            model?.update(pictureInPicturePossible: false, active: false)
            return
        }
        aetherPictureInPicture?.prepare()
    }

    /// Collapses to the mini-player, keeping playback alive.
    func minimise() {
        guard mode == .full else { return }
        mode = .mini
        // Back to browsing: whatever the page showed before playing (position,
        // watched flag, Play label) is now stale.
        stateRevision &+= 1
        onReturnedToBrowsing?(currentRequest)
    }

    /// Returns the player to the whole content area.
    func expand() {
        guard mode == .mini else { return }
        mode = .full
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard self?.playerLayer.player != nil else { return }
            self?.pictureInPicture.prepare()
        }
    }

    /// Ends playback and clears the player.
    func stop() {
        phoneRemote.stop()
        serverNotice = nil
        pausedTimeoutPrompt = nil
        let termination = PlaybackTermination.shared
        if termination.activeStage === self { termination.activeStage = nil }
        let wasPlaying = mode != .hidden
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        aetherPictureInPicture?.stop()
        aetherPictureInPicture = nil
        let stoppedRequest = currentRequest
        if wasPlaying, let session {
            // The stop's final sample is written by the DELETE this task
            // sends; the callback settles once that request has answered (or
            // failed), so the shell re-reads Continue Watching after the server
            // has the last position — never before.
            termination.stopStarted()
            session.finish { [weak self] in
                termination.stopSettled()
                self?.onSessionStopped?(stoppedRequest)
            }
        } else {
            session?.finish()
        }
        engines?.stop()
        session = nil
        engines = nil
        aetherEngine = nil
        model = nil
        playerLayer.player = nil
        hostWindow = nil
        playerSurface = .avPlayer
        mode = .hidden
        if wasPlaying {
            currentRequest = nil
            stateRevision &+= 1
        }
    }
}

/// Hosts the app's single player layer inside SwiftUI.
///
/// The layer is owned by `PlaybackStage`, so the same picture follows the
/// player between the full view and the mini bar instead of being recreated.
struct PlayerLayerHost: NSViewRepresentable {
    let layer: AVPlayerLayer

    func makeNSView(context: Context) -> PlayerLayerHostView {
        PlayerLayerHostView(layer: layer)
    }

    func updateNSView(_ view: PlayerLayerHostView, context: Context) {
        view.attach(layer)
    }
}

/// A view whose own layer is the player's, so the system resizes the video with
/// the view and Picture in Picture has a layer to work with.
final class PlayerLayerHostView: NSView {
    private var hostedLayer: AVPlayerLayer?

    init(layer: AVPlayerLayer) {
        super.init(frame: .zero)
        wantsLayer = true
        self.layer?.backgroundColor = NSColor.black.cgColor
        attach(layer)
    }

    required init?(coder: NSCoder) {
        fatalError("PlayerLayerHostView is created in code")
    }

    /// Puts the layer under this view's own layer.
    ///
    /// One layer serves the whole app, and both the full player and the mini
    /// bar can hold a host at once. Whichever is on screen claims it: the other
    /// detaches when it goes away, so the picture is never left attached to a
    /// view the person cannot see — which is how it appeared only in the
    /// minimised view.
    func attach(_ layer: AVPlayerLayer) {
        guard hostedLayer !== layer else {
            layer.frame = bounds
            return
        }
        hostedLayer?.removeFromSuperlayer()
        hostedLayer = layer
        layer.frame = bounds
        self.layer?.addSublayer(layer)
        // A layer that is added while the player is paused keeps its last
        // frame only if it is redrawn; without this the picture came back
        // black until playback produced a new one.
        layer.setNeedsDisplay()
    }

    /// Releases the layer so another host may take it.
    ///
    /// Only if this host still owns it. Moving between the full player and the
    /// mini bar can create the arriving host before the leaving one is torn
    /// down, so an unconditional removal here would strip a layer the arriving
    /// host had just attached — leaving the picture attached to nothing, which
    /// shows as a black window and video only in Picture in Picture.
    func detach() {
        guard let hostedLayer, hostedLayer.superlayer === self.layer else {
            self.hostedLayer = nil
            return
        }
        hostedLayer.removeFromSuperlayer()
        self.hostedLayer = nil
    }

    override func layout() {
        super.layout()
        hostedLayer?.frame = bounds
    }

    /// A host that leaves the window gives the layer up, so the shape arriving
    /// in its place can take it. Without this the picture stayed attached to
    /// the view that had gone, which is why it appeared only in the minimised
    /// player.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        detach()
    }
}
