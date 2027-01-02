//
//  PlaybackStage+EpisodeNavigation.swift
//  Astrid
//

import Foundation

/// The parameters of one episode transition, kept together so the transition
/// entry point stays small.
nonisolated struct EpisodeTransitionOptions {
    let queue: [String]
    let startPosition: Double?
    let restoresPlayingNext: Bool
    /// Set when the transition goes on to the title's next part.
    var part: NextPart?
    var automaticStarts = 0
}

@MainActor
extension PlaybackStage {
    /// Loads the current season's previous/next episodes once playback starts.
    /// The lookup is off the playback path; the controls stay disabled until
    /// Silo's authoritative season listing answers.
    func beginEpisodeNavigation(for playback: PlaybackRequest, model: PlayerModel) {
        episodeNavigationTask?.cancel()
        seasonEpisodeOrder = []
        let reader = episodeNavigationReader
        let resolver = sourceResolver
        attachEpisodeSwitcher(for: playback, model: model)
        episodeNavigationTask = Task { [weak self] in
            let navigation: EpisodeNavigation
            if let resolver {
                navigation = await resolver.episodeNavigation(for: playback)
            } else {
                navigation = await EpisodeNavigationLoader(reader: reader)
                    .navigation(for: playback, scope: playback.scope)
            }
            guard let self, !Task.isCancelled, self.model === model else { return }
            self.seasonEpisodeOrder = navigation.seasonEpisodeIDs
            model.update(episodeNavigation: navigation)
        }
    }

    /// Starts a fresh playback session for an adjacent episode in the current
    /// season. The old session's final progress sample and DELETE run through
    /// the normal `stop()`/`start()` lifecycle.
    func navigateToAdjacentEpisode(
        _ target: EpisodeNavigationTarget?,
        from current: PlaybackRequest,
        model: PlayerModel
    ) {
        let queue = target.map {
            EpisodeNavigationPlanner.continuationQueue(
                targetEpisodeID: $0.id,
                currentEpisodeID: current.itemID,
                currentQueue: current.queue,
                seasonEpisodeIDs: seasonEpisodeOrder)
        }
        changeEpisode(to: target?.id, queue: queue ?? [], from: current, model: model)
    }

    /// Starts the episode the viewer chose from where they left it. One
    /// transition runs at a time.
    private func changeEpisode(
        to targetID: String?, queue: [String], from current: PlaybackRequest, model: PlayerModel
    ) {
        guard let targetID, targetID != current.itemID,
              self.model === model, currentRequest?.itemID == current.itemID,
              episodeTransitionTask == nil else {
            if self.model === model { model.update(isChangingEpisode: false) }
            return
        }
        beginEpisodeTransition(
            to: targetID, from: current, model: model,
            options: EpisodeTransitionOptions(
                queue: queue, startPosition: nil, restoresPlayingNext: false))
    }

    /// Loads grouping names for the player header. The episode list is read
    /// when the viewer opens it.
    private func attachEpisodeSwitcher(for playback: PlaybackRequest, model: PlayerModel) {
        guard let resolver = sourceResolver, let seriesID = playback.seriesID, !seriesID.isEmpty,
              let season = playback.seasonNumber else { return }
        let switcher = EpisodeSwitcherModel(
            episodeID: playback.itemID, season: season, episodeNumber: playback.episodeNumber,
            source: EpisodeSwitcherModel.Source(
                seasons: { [weak resolver] in await resolver?.seasons(for: playback, seriesID: seriesID) ?? [] },
                episodes: { [weak resolver] season in
                    guard let resolver else { throw CancellationError() }
                    return try await resolver.episodeListing(for: playback, seriesID: seriesID, season: season)
                },
                isServerUnavailable: { [weak resolver] in resolver?.serverUnavailable() ?? false }))
        switcher.onChoose = { [weak self, weak model] choice in
            guard let self, let model else { return }
            guard let current = self.currentRequest else { return model.update(isChangingEpisode: false) }
            let queue = choice.season == season
                ? EpisodeNavigationPlanner.continuationQueue(
                    targetEpisodeID: choice.episodeID, currentEpisodeID: current.itemID,
                    currentQueue: current.queue, seasonEpisodeIDs: choice.seasonEpisodeIDs)
                : EpisodeNavigationPlanner.queue(
                    jumpingTo: choice.episodeID, currentQueue: current.queue,
                    seasonEpisodeIDs: choice.seasonEpisodeIDs)
            self.changeEpisode(to: choice.episodeID, queue: queue, from: current, model: model)
        }
        model.episodeSwitcher = switcher
        switcher.refreshGroupNames()
    }

    /// Goes on to the next part of the title that is playing.
    func continueToPart(_ part: NextPart, of current: PlaybackRequest, model: PlayerModel) {
        guard self.model === model, currentRequest?.itemID == current.itemID, episodeTransitionTask == nil else { return }
        model.update(isChangingEpisode: true)
        beginEpisodeTransition(
            to: current.itemID, from: current, model: model,
            options: EpisodeTransitionOptions(
                queue: current.queue, startPosition: part.position, restoresPlayingNext: false, part: part,
                automaticStarts: model.stillWatching.automaticStarts))
    }

    /// Serialises episode transitions and guards against a stale answer (a
    /// stop, a manual episode choice or another start winning while the next
    /// request is being prepared).
    func beginEpisodeTransition(
        to targetID: String,
        from current: PlaybackRequest,
        model: PlayerModel,
        options: EpisodeTransitionOptions
    ) {
        episodeTransitionGeneration &+= 1
        let generation = episodeTransitionGeneration
        let scopeProvider = profileScope
        let client = playbackStartClient
        let container = playbackContainer
        let window = hostWindow
        let resolver = sourceResolver
        episodeTransitionTask = Task { [weak self] in
            guard let self else { return }
            guard generation == self.episodeTransitionGeneration,
                  !Task.isCancelled,
                  self.model === model,
                  self.currentRequest?.itemID == current.itemID else { return }
            let spoilerRevision = self.episodeSpoilersRevision
            let skipIntervals = self.skipIntervals
            do {
                var request: PlaybackRequest
                if let resolver {
                    request = try await resolver.prepareEpisodeTransition(
                        targetID: targetID, currentScope: current.scope,
                        startPosition: options.startPosition, queue: options.queue, part: options.part)
                } else {
                    let scope = await scopeProvider?()
                    guard let scope else {
                        throw PlaybackSourceError.scopeUnavailable
                    }
                    guard scope == current.scope else {
                        self.failEpisodeTransition(
                            generation: generation, model: model,
                            restoresPlayingNext: options.restoresPlayingNext, error: nil)
                        return
                    }
                    request = try await PlaybackStarter(client: client)
                        .prepare(
                            itemID: targetID, scope: scope,
                            attemptID: UUID().uuidString,
                            startPosition: options.startPosition, positionFileID: options.part?.fileID,
                            queue: options.queue, tracks: options.part?.tracks, container: container)
                }
                if options.part != nil { request.audiobookCredits = current.audiobookCredits }
                self.reconcileEpisodeSpoilers(of: &request, preparedAt: spoilerRevision)
                self.reconcileSkipIntervals(of: &request, preparedWith: skipIntervals)
                guard generation == self.episodeTransitionGeneration,
                      !Task.isCancelled,
                      self.model === model,
                      self.currentRequest?.itemID == current.itemID else { return }
                // `start` calls `stop`, which cancels pending transitions; this
                // one has already succeeded, so clear it first.
                self.episodeTransitionTask = nil
                await self.start(
                    request, relativeTo: window, automaticStarts: options.automaticStarts, part: options.part)
            } catch {
                self.failEpisodeTransition(
                    generation: generation, model: model,
                    restoresPlayingNext: options.restoresPlayingNext, error: error)
            }
        }
    }

    private func failEpisodeTransition(
        generation: UInt64,
        model: PlayerModel,
        restoresPlayingNext: Bool,
        error: Error?
    ) {
        guard generation == episodeTransitionGeneration else { return }
        episodeTransitionTask = nil
        guard self.model === model else { return }
        model.update(isChangingEpisode: false)
        if restoresPlayingNext {
            model.restorePlayingNext()
        } else if let error {
            let message = (error as? PlaybackStartError)?.message
                ?? (error as? PlaybackSourceError)?.message
                ?? L10n.string("Playback could not start.")
            model.show(PlaybackNotice(kind: .failure, message: message))
        }
    }
}
