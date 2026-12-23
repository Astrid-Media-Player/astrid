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
}

@MainActor
extension PlaybackStage {
    /// Loads the current season's previous/next episodes once playback starts.
    /// The lookup is off the playback path; the controls stay disabled until
    /// Silo's authoritative season listing answers.
    func beginEpisodeNavigation(for playback: PlaybackRequest, model: PlayerModel) {
        guard !(playback.transport is OfflinePlaybackTransport) else { return }
        episodeNavigationTask?.cancel()
        seasonEpisodeOrder = []
        let reader = episodeNavigationReader
        episodeNavigationTask = Task { [weak self] in
            let navigation = await EpisodeNavigationLoader(reader: reader)
                .navigation(for: playback, scope: playback.scope)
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
        guard let target, target.id != current.itemID,
              self.model === model, currentRequest?.itemID == current.itemID,
              episodeTransitionTask == nil else {
            if self.model === model { model.update(isChangingEpisode: false) }
            return
        }
        let queue = EpisodeNavigationPlanner.continuationQueue(
            targetEpisodeID: target.id,
            currentEpisodeID: current.itemID,
            currentQueue: current.queue,
            seasonEpisodeIDs: seasonEpisodeOrder)
        beginEpisodeTransition(
            to: target.id, from: current, model: model,
            options: EpisodeTransitionOptions(
                queue: queue, startPosition: nil, restoresPlayingNext: false))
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
        episodeTransitionTask = Task { [weak self] in
            let scope = await scopeProvider?()
            guard let self else { return }
            guard generation == self.episodeTransitionGeneration,
                  !Task.isCancelled,
                  self.model === model,
                  self.currentRequest?.itemID == current.itemID else { return }
            guard let scope, scope == current.scope else {
                self.failEpisodeTransition(
                    generation: generation, model: model,
                    restoresPlayingNext: options.restoresPlayingNext, error: nil)
                return
            }
            let spoilerRevision = self.episodeSpoilersRevision
            do {
                var request = try await PlaybackStarter(client: client)
                    .prepare(
                        itemID: targetID, scope: scope,
                        attemptID: UUID().uuidString,
                        startPosition: options.startPosition, queue: options.queue,
                        container: container)
                self.reconcileEpisodeSpoilers(of: &request, preparedAt: spoilerRevision)
                guard generation == self.episodeTransitionGeneration,
                      !Task.isCancelled,
                      self.model === model,
                      self.currentRequest?.itemID == current.itemID else { return }
                // `start` calls `stop`, which cancels pending transitions; this
                // one has already succeeded, so clear it first.
                self.episodeTransitionTask = nil
                await self.start(request, relativeTo: window)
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
                ?? L10n.string("Playback could not start.")
            model.show(PlaybackNotice(kind: .failure, message: message))
        }
    }
}
