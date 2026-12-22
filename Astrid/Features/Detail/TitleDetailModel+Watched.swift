//
//  TitleDetailModel+Watched.swift
//  Astrid
//
//  Confirmed local watched-state changes and reconciliation with in-flight
//  server reads, so an older snapshot cannot revert a newer write.
//

import Foundation

@MainActor
extension TitleDetailModel {
    /// Brings the series page in line after the season listing marked one
    /// episode watched or unwatched on the server.
    ///
    /// The fresh state is applied locally at once so the season cards, the
    /// page's Play button and the title's watched flag follow the episode
    /// without a reload, then the page re-reads the server's own rollups in
    /// the background so its counts are exact.
    func episodeWatchedChanged(_ episodeID: String, watched: Bool) {
        var changed = false
        for (number, list) in episodesBySeason {
            guard let index = list.firstIndex(where: { $0.id == episodeID }) else { continue }
            var updated = list
            let progress = EpisodeProgress(
                played: watched,
                isInProgress: false,
                positionSeconds: nil,
                durationSeconds: updated[index].progress?.durationSeconds)
            updated[index] = updated[index].replacingProgress(progress)
            episodesBySeason[number] = updated
            changed = true
        }
        for index in seasons.indices {
            let list = episodesBySeason[seasons[index].seasonNumber] ?? []
            guard !list.isEmpty else { continue }
            applySeasonProgress(at: index, episodes: list)
        }
        rebuildEpisodes()
        if changed { watchedRevision += 1 }
        if detail?.isSeries == true {
            Task { [weak self] in await self?.refreshPlaybackState() }
        }
    }

    /// Brings the series page in line after a whole season was marked watched
    /// or unwatched on the server (`markWatched` / `unmarkWatched` on the
    /// season expands to its episodes).
    ///
    /// The season's loaded episodes and the season card are updated at once,
    /// then the page re-reads the server's own rollups in the background so
    /// its counts are exact.
    func seasonWatchedChanged(_ seasonID: String, watched: Bool) {
        guard let index = seasons.firstIndex(where: { $0.id == seasonID }) else { return }
        let number = seasons[index].seasonNumber
        if var list = episodesBySeason[number] {
            for position in list.indices {
                let progress = EpisodeProgress(
                    played: watched,
                    isInProgress: false,
                    positionSeconds: nil,
                    durationSeconds: list[position].progress?.durationSeconds)
                list[position] = list[position].replacingProgress(progress)
            }
            episodesBySeason[number] = list
            applySeasonProgress(at: index, episodes: list)
        } else {
            let count = seasons[index].episodeCount
            seasons[index].isPlayed = watched
            seasons[index].rollup = WatchRollup(
                played: watched,
                watchedCount: watched ? count : 0,
                unplayedCount: watched ? 0 : count,
                inProgressCount: 0)
        }
        watchedRevision += 1
        rebuildEpisodes()
        if detail?.isSeries == true {
            Task { [weak self] in await self?.refreshPlaybackState() }
        }
    }

    /// Sets one season's watched rollup from its episode list.
    func applySeasonProgress(at index: Int, episodes list: [EpisodeSummary]) {
        let played = list.filter(\.isPlayed).count
        let unfinished = list.filter { !$0.isPlayed && ($0.progress?.isUnfinished ?? false) }.count
        seasons[index].isPlayed = played == list.count
        seasons[index].rollup = WatchRollup(
            played: played == list.count,
            watchedCount: played,
            unplayedCount: max(list.count - played - unfinished, 0),
            inProgressCount: unfinished)
    }

    /// Replaces a fresh episode read with local watched progress confirmed
    /// while that read was in flight, so a stale server snapshot cannot turn
    /// a just-toggled row (or its season rollup) back.
    func reconcileEpisodeWatchedProgress(
        fresh: [EpisodeSummary],
        previous: [EpisodeSummary],
        current: [EpisodeSummary]
    ) -> (episodes: [EpisodeSummary], preserved: Bool) {
        guard !previous.isEmpty, !current.isEmpty else { return (fresh, false) }
        let previousByID = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        let currentByID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var preserved = false
        let episodes = fresh.map { episode -> EpisodeSummary in
            guard let previousEpisode = previousByID[episode.id],
                  let currentEpisode = currentByID[episode.id],
                  currentEpisode.progress != previousEpisode.progress else {
                return episode
            }
            preserved = true
            return episode.replacingProgress(currentEpisode.progress)
        }
        return (episodes, preserved)
    }
}
