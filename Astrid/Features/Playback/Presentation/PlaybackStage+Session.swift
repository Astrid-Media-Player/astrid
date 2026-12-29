//
//  PlaybackStage+Session.swift
//  Astrid
//

import Foundation

@MainActor
extension PlaybackStage {
    /// Whether the window shows the traditional title bar with the app's name:
    /// true while the full player is on screen and its controls and navigation
    /// are hidden, so the picture is not left without either chrome.
    var showsTitleBar: Bool {
        mode == .full && model?.controls.isShown == false
    }

    /// Whether the active (or loading) playback is reading a completed local
    /// download rather than a Silo stream. Local playback belongs to this Mac
    /// and must remain presentable regardless of server connectivity.
    var isOfflinePlayback: Bool {
        model?.isOfflinePlayback == true || session?.isOffline == true
            || currentRequest?.isOfflinePlayback == true
    }

    /// Takes the presented pause-timeout prompt if it is still the one the
    /// viewer answered. Clears it immediately so a repeated answer or a failed
    /// resume never leaves or repeats the prompt.
    func consumePausedTimeoutPrompt(_ prompt: ResumePrompt) -> Bool {
        guard pausedTimeoutPrompt?.id == prompt.id else { return false }
        pausedTimeoutPrompt = nil
        return true
    }

    /// Builds the session for a playback against the engine router and carries
    /// over the request's watch context (audio tracks, scope, subtitles and
    /// the playing-next lookup).
    func makeSession(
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
            serverFeatures: playback.serverFeatures,
            capabilityProbe: playback.capabilityProbe)
        session.playRequestedAt = playback.requestedAt
        model.isOfflinePlayback = session.isOffline
        session.watchAudioTracks = playback.audioTracks
        session.watchEffectiveAudioTrackIndex = playback.effectiveAudioTrackIndex
        session.originalScope = playback.scope
        session.originalWatch = playback.watch
        model.skipper.settings = playback.markerSkips
        session.playbackArtwork = playback.artwork
        let preferredVersion = playback.watch.version(playback.startRequest.fileID)
        session.originalFilePath = preferredVersion?.filePath ?? preferredVersion?.fileName
        session.originalPreferredSubtitleLanguage = playback.preferredSubtitleLanguage
        session.titleTracks = playback.titleTracks
        session.initialSubtitlePreference = playback.initialSubtitlePreference
        session.subtitleSyncSeconds = playback.subtitleSyncSeconds
        if let playbackContainer, !playback.isBroadcast {
            let store = SubtitleDelayStore(
                container: playbackContainer, server: playback.scope.baseURL.absoluteString,
                profile: playback.scope.profileID, item: playback.itemID)
            session.episodeAudioStore = EpisodeAudioStore(container: playbackContainer, scope: playback.scope, watch: playback.watch)
            session.subtitleDelayStore = store
            session.subtitleDelaySeconds = store.load()
            model.update(subtitleDelaySeconds: session.subtitleDelaySeconds, supportsDelay: false)
        }
        if let sourceResolver {
            session.playingNext = (
                loader: PlayingNextLoader(reader: sourceResolver.playingNextReader(for: playback)),
                request: playback)
        } else if !session.isOffline {
            session.playingNext = (loader: PlayingNextLoader(reader: HomeClient()), request: playback)
        }
        return session
    }
}

extension PlaybackStage {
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

    /// The viewer asked to play the announced "playing next" item now: a fresh
    /// start for that item, with the rest of the continuation queue after it.
    func advanceToPlayingNext(_ current: PlaybackRequest) {
        guard let model, let next = model.playingNext?.id, next != current.itemID,
              self.model === model, currentRequest?.itemID == current.itemID,
              episodeTransitionTask == nil else {
            if let model, self.model === model { model.restorePlayingNext() }
            return
        }
        let remaining = Array(current.queue.dropFirst())
        let queue = remaining.isEmpty ? [next] : remaining
        beginEpisodeTransition(
            to: next, from: current, model: model,
            options: EpisodeTransitionOptions(
                queue: queue, startPosition: 0, restoresPlayingNext: true))
    }
}

extension PlaybackStage {
    func configureSession(_ session: PlayerSession, model: PlayerModel, playback: PlaybackRequest) {
        if let book = playback.watch.audiobookTimeline {
            model.bookOffset = book.parts.first { $0.fileID == playback.startRequest.fileID }?.offset ?? 0
            model.onBookSeek = { [weak self, weak model] position in
                guard let self, self.model === model else { return }
                self.seekInBook(to: position)
            }
        }
        if !session.isOffline, !playback.isBroadcast {
            session.onProgressSample = { [weak self] position, duration in
                self?.onPlaybackProgress?(playback, position, duration)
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
        if playback.watch.isAudiobook { session.speedStore = PlayerSpeedStore(audiobook: true) }
        session.volumeStore = volumeStore
    }
}
