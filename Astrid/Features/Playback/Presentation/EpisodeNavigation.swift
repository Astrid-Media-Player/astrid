//
//  EpisodeNavigation.swift
//  Astrid
//

import Foundation

/// One adjacent episode of the playing item's season, from Silo's
/// `listSeasonEpisodes` order. It carries just what the transport controls
/// need to name the destination.
nonisolated struct EpisodeNavigationTarget: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let numbering: String

    init(_ episode: EpisodeSummary) {
        id = episode.id
        title = episode.title
        numbering = episode.numbering
    }
}

/// The same-season episode navigation available for the playing item,
/// resolved from Silo's authoritative season listing.
nonisolated struct EpisodeNavigation: Equatable, Sendable {
    let previous: EpisodeNavigationTarget?
    let next: EpisodeNavigationTarget?
    /// The playable rows of the current season in Silo's order, so a manual
    /// transition keeps the automatic-continuation queue in the same order.
    let seasonEpisodeIDs: [String]

    static let none = EpisodeNavigation(previous: nil, next: nil, seasonEpisodeIDs: [])
}

/// Picks the previous and next episodes within the current season.
///
/// Silo's `listSeasonEpisodes` returns a season's episodes in its
/// authoritative order (episode number ascending, with multi-episode rows
/// covering their whole range), so that order is kept rather than re-sorted
/// here. Rows without a readable file are skipped, matching the existing
/// playback resolver and Silo's own player. Standalone items — and items
/// without a series/season identity — have no episodic navigation.
nonisolated enum EpisodeNavigationPlanner {
    static func navigation(
        currentEpisodeID: String,
        seasonNumber: Int?,
        episodeNumber: Int?,
        episodes: [EpisodeSummary]
    ) -> EpisodeNavigation {
        guard let seasonNumber else { return .none }
        let season = episodes.filter { $0.seasonNumber == seasonNumber }
        guard !season.isEmpty else { return .none }
        guard let index = rowIndex(
            currentEpisodeID: currentEpisodeID, episodeNumber: episodeNumber, in: season) else { return .none }
        let previous = season[..<index].last(where: \.hasReadableFile)
            .map(EpisodeNavigationTarget.init)
        let next = season[(index + 1)...].first(where: \.hasReadableFile)
            .map(EpisodeNavigationTarget.init)
        return EpisodeNavigation(
            previous: previous,
            next: next,
            seasonEpisodeIDs: season.filter(\.hasReadableFile).map(\.id))
    }

    /// The row of a season that plays an episode: its own, or the
    /// multi-episode row whose range covers it.
    static func rowIndex(
        currentEpisodeID: String, episodeNumber: Int?, in season: [EpisodeSummary]
    ) -> Int? {
        if let index = season.firstIndex(where: { $0.id == currentEpisodeID }) { return index }
        guard let episodeNumber else { return nil }
        return season.firstIndex { row in
            let end = row.episodeNumberEnd.map { max($0, row.episodeNumber) } ?? row.episodeNumber
            return row.episodeNumber...end ~= episodeNumber
        }
    }

    /// The continuation queue after a jump to another season. What the current
    /// queue holds before the target would replay or skip seasons, so only the
    /// part that follows it is kept. Otherwise the target's own season plays
    /// on, and the Next Up lookup finds the season after it.
    static func queue(
        jumpingTo targetEpisodeID: String, currentQueue: [String], seasonEpisodeIDs: [String]
    ) -> [String] {
        if let index = currentQueue.firstIndex(of: targetEpisodeID) { return Array(currentQueue[index...]) }
        guard let index = seasonEpisodeIDs.firstIndex(of: targetEpisodeID) else { return [targetEpisodeID] }
        return Array(seasonEpisodeIDs[index...])
    }

    /// Builds the automatic-continuation queue for a manual episode choice:
    /// the current season from the target onward in Silo's order, followed by
    /// any future seasons the original request already queued.
    static func continuationQueue(
        targetEpisodeID: String,
        currentEpisodeID: String,
        currentQueue: [String],
        seasonEpisodeIDs: [String]
    ) -> [String] {
        if let index = seasonEpisodeIDs.firstIndex(of: targetEpisodeID) {
            var queue = Array(seasonEpisodeIDs[index...])
            let season = Set(seasonEpisodeIDs)
            for id in currentQueue where !season.contains(id) && !queue.contains(id) {
                queue.append(id)
            }
            return queue
        }
        if let index = currentQueue.firstIndex(of: targetEpisodeID) {
            return Array(currentQueue[index...])
        }
        var queue = [targetEpisodeID]
        let currentIndex = currentQueue.firstIndex(of: currentEpisodeID) ?? 0
        for id in currentQueue.dropFirst(currentIndex + 1) where !queue.contains(id) {
            queue.append(id)
        }
        return queue
    }
}

/// Reads the current season from Silo and resolves its previous/next
/// neighbours. Reuses the existing `PlayingNextReading` season-episode read.
nonisolated struct EpisodeNavigationLoader: Sendable {
    let reader: any PlayingNextReading

    func navigation(for request: PlaybackRequest, scope: ProfileScope) async -> EpisodeNavigation {
        guard let seriesID = request.seriesID, !seriesID.isEmpty,
              let season = request.seasonNumber else {
            return .none
        }
        guard let episodes = try? await reader.seasonEpisodes(
            seriesID: seriesID, season: season, scope: scope),
            !Task.isCancelled else {
            return .none
        }
        return EpisodeNavigationPlanner.navigation(
            currentEpisodeID: request.itemID,
            seasonNumber: season,
            episodeNumber: request.episodeNumber,
            episodes: episodes)
    }
}
