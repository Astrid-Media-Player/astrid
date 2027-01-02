//
//  PlaybackSourceResolver+EpisodeListing.swift
//  Astrid
//

import Foundation

/// One season's episodes, and which of them this Mac can play without Silo.
nonisolated struct EpisodeListing: Equatable, Sendable {
    let episodes: [EpisodeSummary]
    let downloadedIDs: Set<String>
    /// Silo did not answer, so only the downloads are listed.
    var isLocalOnly = false

    /// This answer over an earlier one. An outage marks the episodes that need
    /// Silo instead of taking them off the list.
    func replacing(_ earlier: EpisodeListing?) -> EpisodeListing {
        guard isLocalOnly, let earlier, !earlier.isLocalOnly else { return self }
        return EpisodeListing(episodes: earlier.episodes, downloadedIDs: downloadedIDs)
    }
}

@MainActor
extension PlaybackSourceResolver {
    /// Local episodes of a season, in canonical episode order, validated as
    /// actually playable. Used when Silo cannot be reached and for immediate
    /// offline previous/next and automatic continuation.
    func localEpisodes(seriesID: String, season: Int) -> [EpisodeSummary] {
        localEpisodes(seriesID: seriesID).filter { $0.seasonNumber == season }
    }

    private func localEpisodes(seriesID: String) -> [EpisodeSummary] {
        guard let manager = downloadManager() else { return [] }
        return manager.records.compactMap { record -> EpisodeSummary? in
            // The manifest is read from disk, so skip other series first.
            guard record.isPlayable, (record.seriesID ?? seriesID) == seriesID,
                  let data = manager.offlinePlaybackData(downloadID: record.downloadID) else { return nil }
            let manifest = data.manifest
            guard record.seriesID ?? manifest.seriesID ?? data.contentID == seriesID,
                  let season = record.seasonNumber ?? manifest.seasonNumber,
                  let episodeID = record.episodeID ?? data.episodeID,
                  let episodeNumber = record.episodeNumber ?? manifest.episodeNumber else { return nil }
            let runtimeMinutes = manifest.runtime
                ?? Int(saturating: (manifest.durationSeconds / 60).rounded())
            return EpisodeSummary(
                id: episodeID, seasonNumber: season, episodeNumber: episodeNumber,
                episodeNumberEnd: nil, title: record.title,
                overview: manifest.overview ?? "",
                runtimeMinutes: max(0, runtimeMinutes), airDate: "",
                stillURL: data.backdropURL ?? data.posterURL,
                hasReadableFile: true,
                progress: manager.localProgress(for: episodeID).map(EpisodeProgress.init),
                seriesTitle: manifest.seriesTitle ?? "",
                stillIsEpisodeStill: false)
        }.sorted { left, right in
            (left.seasonNumber, left.episodeNumber, left.id) < (right.seasonNumber, right.episodeNumber, right.id)
        }
    }

    /// The seasons to browse from the player: Silo's, or the downloaded ones
    /// when it cannot answer.
    func seasons(for request: PlaybackRequest, seriesID: String) async -> [EpisodeSwitcherModel.Season] {
        if let scope = await listingScope(for: request),
           let seasons = try? await seasonsReader().seasons(seriesID: seriesID, scope), !seasons.isEmpty {
            return seasons.map { EpisodeSwitcherModel.Season(number: $0.seasonNumber, title: $0.label) }
        }
        let knownGroups = downloadManager()?.episodeGroups[seriesID]
        return Set(localEpisodes(seriesID: seriesID).map(\.seasonNumber)).sorted()
            .map { EpisodeSwitcherModel.Season(number: $0, title: knownGroups?[$0]?.label) }
    }

    /// One season's episodes for the player: Silo's, or the downloaded ones
    /// when it cannot answer.
    func episodeListing(
        for request: PlaybackRequest, seriesID: String, season: Int
    ) async throws -> EpisodeListing {
        let scope = await listingScope(for: request)
        let local = localEpisodes(seriesID: seriesID, season: season)
        let downloaded = Set(local.map(\.id))
        guard let scope else {
            guard !local.isEmpty else { throw PlaybackSourceError.serverUnavailable }
            return EpisodeListing(episodes: local, downloadedIDs: downloaded, isLocalOnly: true)
        }
        do {
            let episodes = try await navigationReader().seasonEpisodes(
                seriesID: seriesID, season: season, scope: scope)
            return EpisodeListing(
                episodes: episodes.isEmpty ? local : episodes.map { withPendingProgress($0, downloaded) },
                downloadedIDs: downloaded)
        } catch {
            try Task.checkCancellation()
            guard !local.isEmpty else {
                throw serverUnavailable() ? PlaybackSourceError.serverUnavailable : error
            }
            return EpisodeListing(episodes: local, downloadedIDs: downloaded, isLocalOnly: true)
        }
    }

    /// A position watched offline is newer than Silo's until it has synced.
    private func withPendingProgress(_ episode: EpisodeSummary, _ downloaded: Set<String>) -> EpisodeSummary {
        guard downloaded.contains(episode.id),
              let progress = downloadManager()?.localProgress(for: episode.id), progress.pending else { return episode }
        return episode.replacingProgress(EpisodeProgress(progress))
    }

    /// The scope to read listings with, or nil while Silo is out of reach. The
    /// profile's live scope outlasts the one a long playback started with, and
    /// a downloaded episode's own scope carries no credentials.
    private func listingScope(for request: PlaybackRequest) async -> ProfileScope? {
        guard !serverUnavailable() else { return nil }
        let live = await scopeProvider()
        if let live, live.addressesSameProfile(as: request.scope) { return live }
        return request.isOfflinePlayback ? live : request.scope
    }
}

private nonisolated extension EpisodeProgress {
    init(_ local: LocalPlaybackProgress) {
        self.init(
            played: local.isComplete, isInProgress: local.savedResumePosition != nil,
            positionSeconds: local.positionSeconds, durationSeconds: local.durationSeconds)
    }
}
