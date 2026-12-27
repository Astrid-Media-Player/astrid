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
    /// The TV channel being watched. It starts each programme on this stage, and
    /// ends with it.
    @ObservationIgnored private(set) var channel: ChannelPlayback?
    @ObservationIgnored private(set) var liveStream: LiveStreamPlayer?
    /// The model the player UI observes.
    private(set) var model: PlayerModel?
    /// The request behind the current (or last) playback: the item, its
    /// episode numbering and the automatic-continuation queue.
    private(set) var currentRequest: PlaybackRequest?
    var serverNotice: PlayerServerNotice?
    /// A stream could not reach the server.
    var onServerUnreachable: (() -> Void)?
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
    @ObservationIgnored weak var hostWindow: NSWindow?
    @ObservationIgnored private var screenObservers: [NSObjectProtocol] = []
    /// Picture in Picture for the app's one player layer (AVFoundation path).
    @ObservationIgnored private lazy var pictureInPicture = PictureInPictureController(layer: playerLayer)
    /// Picture in Picture for the AetherEngine surface.
    @ObservationIgnored private var aetherPictureInPicture: AetherPictureInPictureController?

    @ObservationIgnored var volumeStore = PlayerVolumeStore()
    /// Source resolution for playback starts, transitions and navigation.
    @ObservationIgnored var sourceResolver: PlaybackSourceResolver?
    /// Mirrors streamed progress into the matching local download row.
    @ObservationIgnored var onPlaybackProgress: (@MainActor (PlaybackRequest, Double, Double) -> Void)?
    /// The Silo reader for the current season's episode ordering. Injectable
    /// so the transition wiring can be tested without a server.
    @ObservationIgnored var episodeNavigationReader: any PlayingNextReading = HomeClient()
    /// Builds the next episode's playback request from Silo's data. Injectable
    /// alongside `episodeNavigationReader` for tests.
    @ObservationIgnored var playbackStartClient: any PlaybackStarting = HomeClient()
    /// The latest profile episode-spoiler settings once the profile's
    /// effective settings have been read, with a revision so a playback
    /// request prepared before a preference change picks up the new value.
    @ObservationIgnored private(set) var episodeSpoilers = EpisodeSpoilerSettings.off
    @ObservationIgnored private(set) var episodeSpoilersRevision: UInt64 = 0
    /// The profile's latest skip intervals, for players no request describes.
    @ObservationIgnored var interceptPlayNext: ((String) -> Bool)? // A shuffle picks its own next item.
    @ObservationIgnored var skipIntervals = PlaybackSkipIntervals.standard
    @ObservationIgnored var skipIntervalRead: Task<Void, Never>?
    @ObservationIgnored var episodeNavigationTask: Task<Void, Never>?
    @ObservationIgnored var episodeTransitionTask: Task<Void, Never>?
    @ObservationIgnored var episodeTransitionGeneration: UInt64 = 0
    /// The current season's playable episode IDs in Silo's order.
    @ObservationIgnored var seasonEpisodeOrder: [String] = []

    var isPlaying: Bool { model?.isPlaying ?? false }
    var title: String { model?.title ?? "" }
    var subtitle: String? { model?.subtitle }
    /// Whether the viewer dismissed the playing-next card for the current
    /// item: at the end of media it means "don't auto-play the next one".
    var isPlayingNextDismissed: Bool { model?.isPlayingNextDismissed ?? false }

    /// Starts playback and shows the player over the content. Returns the
    /// presented model when this request is still the active presentation
    /// after startup; nil when a newer start, stop or timeout replaced it.
    @discardableResult
    func start(
        _ playback: PlaybackRequest, relativeTo window: NSWindow?, automaticStarts: Int = 0,
        channel: ChannelPlayback? = nil
    ) async -> PlayerModel? {
        let shape = clear(for: channel)
        PlaybackTermination.shared.activeStage = self
        currentRequest = playback
        SubtitleAppearance.shared.apply(playback.subtitleAppearance)

        let router = makeRouter()
        router.aetherEngine.watch = playback.watch
        router.aetherEngine.mixToStereo = playback.mixesOriginalToStereo
        let model = makeModel(for: playback)
        model.channel = channel?.info
        model.stillWatching.automaticStarts = automaticStarts
        if case .playNext = playback.endOfMediaAction(playingNextDismissed: false) {
            model.hasAutomaticContinuation = true
        }
        let session = makeSession(for: playback, model: model, router: router)
        if !session.isOffline, !playback.isBroadcast {
            session.onProgressSample = { [weak self] position, duration in
                guard let self, let request = self.currentRequest else { return }
                self.onPlaybackProgress?(request, position, duration)
            }
        }
        session.outage.onServerUnreachable = { [weak self] in self?.onServerUnreachable?() }
        session.onServerNotice = { [weak self] notice in self?.serverNotice = notice }
        session.onPausedTimeout = { [weak self, weak session] position, tracks in
            guard let self, self.session === session, let request = self.currentRequest else { return }
            if let channel = self.channel { return channel.programPausedTooLong() }
            let offlineDownloadID = request.isOfflinePlayback
                ? self.sourceResolver?.localDownload(forItemID: request.itemID)?.downloadID : nil
            self.stop()
            self.pausedTimeoutPrompt = ResumePrompt(
                itemID: request.itemID, scope: request.scope, watch: request.watch,
                position: position, queue: request.queue, tracks: tracks,
                offlineDownloadID: offlineDownloadID, positionFileID: tracks?.fileID)
        }
        session.onPartEnded = { [weak self, weak session] part in
            guard let self, self.session === session, let model = self.model, let request = self.currentRequest else { return }
            self.continueToPart(part, of: request, model: model)
        }
        session.volumeStore = volumeStore
        self.model = model
        self.session = session
        mode = shape
        hostWindow = window ?? hostWindow
        if !playback.isBroadcast { beginEpisodeNavigation(for: playback, model: model) }
        configurePictureInPicture(for: model, router: router)
        observeScreenChanges(for: window)
        let task = Task { await session.begin(request: playback.startRequest) }
        session.attemptTask = task
        await task.value
        guard self.session === session, self.model === model, mode != .hidden else { return nil }
        return model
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
        model.episodeSpoilers = playback.episodeSpoilers
        skipIntervals = playback.skipIntervals
        model.update(skipIntervals: skipIntervals)
        model.onPlayNext = { [weak self] in
            guard let self, let current = self.currentRequest,
                  self.interceptPlayNext?(self.model?.playingNext?.id ?? "") != true else { return }
            self.advanceToPlayingNext(current)
        }
        model.onPreviousEpisode = { [weak self, weak model] in
            guard let self, let model, let current = self.currentRequest else {
                model?.update(isChangingEpisode: false)
                return
            }
            self.navigateToAdjacentEpisode(model.previousEpisode, from: current, model: model)
        }
        model.onNextEpisode = { [weak self, weak model] in
            guard let self, let model, let current = self.currentRequest else {
                model?.update(isChangingEpisode: false)
                return
            }
            self.navigateToAdjacentEpisode(model.nextEpisode, from: current, model: model)
        }
        model.onStop = { [weak self] in
            self?.stop()
        }
        model.onEnded = { [weak self] in
            guard let self else { return }
            if let channel = self.channel { return channel.programEnded() }
            self.stateRevision &+= 1
            if let request = self.currentRequest {
                guard self.model?.asksStillWatching != true else { return }
                self.onItemEnded?(request)
            }
        }
        return model
    }

    /// Adopts the profile's latest episode-spoiler switches for the player,
    /// including a playback that is still being prepared.
    func updateEpisodeSpoilers(_ settings: EpisodeSpoilerSettings) {
        episodeSpoilers = settings
        episodeSpoilersRevision &+= 1
        model?.episodeSpoilers = settings
    }

    /// Clears the cached switches when the acting profile changes.
    func resetEpisodeSpoilers() {
        episodeSpoilers = .off
        episodeSpoilersRevision &+= 1
        model?.episodeSpoilers = .off
    }

    /// Uses the latest switch values learned while `request` was being
    /// prepared, or adopts the request's fresh effective read when it is
    /// newer than the cached snapshot.
    func reconcileEpisodeSpoilers(
        of request: inout PlaybackRequest,
        preparedAt revision: UInt64
    ) {
        if episodeSpoilersRevision != revision {
            request.episodeSpoilers = episodeSpoilers
        } else if request.episodeSpoilers != episodeSpoilers {
            episodeSpoilers = request.episodeSpoilers
            episodeSpoilersRevision &+= 1
        }
        model?.episodeSpoilers = request.episodeSpoilers
    }

    /// Reads the profile scope for the playing-next continuation (the shell
    /// hands the same scope provider the rest of playback uses).
    @ObservationIgnored var profileScope: (@MainActor () async -> ProfileScope?)?

    /// Watches the host window for a move to another display, and that display
    /// for a change such as HDR being turned on. The plan's native HDR presentation is decided against the output, so a new display
    /// is renegotiated through an `output_change` replan rather than left on
    /// the old display's plan.
    private func observeScreenChanges(for window: NSWindow?) {
        screenObservers.forEach(NotificationCenter.default.removeObserver)
        screenObservers = []
        guard let window else { return }
        let changes: [(Notification.Name, Any?)] = [
            (NSWindow.didChangeScreenNotification, window),
            (NSApplication.didChangeScreenParametersNotification, nil)
        ]
        screenObservers = changes.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let screen = self.hostWindow?.screen else { return }
                    self.playerLayer.contentsScale = screen.backingScaleFactor
                    self.session?.noteDisplayChanged(screen: screen)
                    self.channel?.outputChanged()
                }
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
        let watched = channel
        channel = nil
        tearDown()
        watched?.stop()
    }

    private func tearDown() {
        liveStream?.finish()
        liveStream = nil
        episodeNavigationTask?.cancel()
        episodeNavigationTask = nil
        episodeTransitionTask?.cancel()
        episodeTransitionTask = nil
        episodeTransitionGeneration &+= 1
        seasonEpisodeOrder = []
        phoneRemote.stop()
        serverNotice = nil
        pausedTimeoutPrompt = nil
        let termination = PlaybackTermination.shared
        if termination.activeStage === self { termination.activeStage = nil }
        let wasPlaying = mode != .hidden
        screenObservers.forEach(NotificationCenter.default.removeObserver)
        screenObservers = []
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

extension PlaybackStage {
    /// Makes room for the next picture. A channel's programmes follow one
    /// another in the shape the viewer left the player in, and its live session
    /// goes on between them; anything else ends what was playing.
    private func clear(for next: ChannelPlayback?) -> PlaybackStageMode {
        guard let next, next === channel else {
            stop()
            channel = next
            return .full
        }
        let shape = mode == .hidden ? .full : mode
        let window = hostWindow
        tearDown()
        hostWindow = window
        return shape
    }

    private func makeRouter() -> PlaybackEngineRouter {
        let router = PlaybackEngineRouter()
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
        return router
    }

    /// Shows a channel that has no picture: one being opened, or one that says
    /// why it shows nothing.
    func present(_ model: PlayerModel, channel: ChannelPlayback) {
        let shape = clear(for: channel)
        PlaybackTermination.shared.activeStage = self
        model.onStop = { [weak self] in self?.stop() }
        self.model = model
        mode = shape
    }

    /// Puts a live session's picture on the stage. The caller begins the player.
    func startLive(model: PlayerModel, channel: ChannelPlayback, windowSeconds: Double) -> LiveStreamPlayer {
        let shape = clear(for: channel)
        PlaybackTermination.shared.activeStage = self
        let router = makeRouter()
        model.onStop = { [weak self] in self?.stop() }
        let player = LiveStreamPlayer(
            model: model, channel: channel.info, engine: router, volumeStore: volumeStore, windowSeconds: windowSeconds)
        self.model = model
        liveStream = player
        mode = shape
        hostWindow = hostWindow ?? NSApp.keyWindow
        configurePictureInPicture(for: model, router: router)
        observeScreenChanges(for: hostWindow)
        return player
    }

    /// Cover browsing while capabilities, preferences and the route are resolved.
    /// The model itself identifies this request if Stop or another Play wins.
    func prepare(
        watch: WatchState, itemID: String, scope: ProfileScope? = nil, offline: Bool = false
    ) -> PlayerModel {
        stop()
        let loading = PlayerModel(title: watch.title, subtitle: watch.subtitleLine,
                                  itemID: itemID, backdropURL: watch.playerBackdropURL,
                                  artworkServer: scope.map(ArtworkServerContext.init(scope:)))
        loading.isOfflinePlayback = offline
        loading.episodeSpoilers = episodeSpoilers
        loading.update(skipIntervals: skipIntervals)
        loading.onStop = { [weak self] in self?.stop() }
        model = loading
        mode = .full
        return loading
    }
}
