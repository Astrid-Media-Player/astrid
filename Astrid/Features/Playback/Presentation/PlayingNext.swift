//
//  PlayingNext.swift
//  Astrid
//

import Foundation

/// The next episode the player announces as playing next: what it is, where
/// its thumbnail lives, and where in the profile's progress this item sits.
///
/// Pure value type. It is derived from Silo's documented reads (`listProgress`
/// for the in-progress position, `listSeasonEpisodes` for the episode's own
/// facts, and the `PlaybackResolver` queue for what follows) — never from
/// undocumented endpoints.
nonisolated struct PlayingNextItem: Equatable, Sendable {
    /// The episode's catalogue id (`content_id`).
    let id: String
    let title: String
    let seasonNumber: Int
    let episodeNumber: Int
    let episodeNumberEnd: Int?
    /// The episode's presigned still, when the listing carries one.
    let stillURL: URL?
    let overview: String
    /// The episode's runtime in source seconds, when the listing knows it.
    let runtimeSeconds: Double?
    /// An empty catalogue series title also prevents a movie suggestion from
    /// inheriting the finishing episode's series name.
    var seriesTitle: String?
    /// Whether the item is an episode (spoiler protection covers episodes only).
    let isEpisode: Bool
    /// Whether `stillURL` is the episode's own still; nil when unknown.
    var stillIsEpisodeStill: Bool?
    /// The next episode's watch state, for spoiler protection.
    var isPlayed: Bool = false
    var isInProgress: Bool = false
    var positionSeconds: Double?
    var seriesID: String?

    /// An episode is unwatched while it is neither played nor in progress.
    var isUnwatchedEpisode: Bool {
        isEpisode
            && EpisodeSpoilerSettings.isUnwatched(
                played: isPlayed, isInProgress: isInProgress, positionSeconds: positionSeconds)
    }

    func hidesImage(_ settings: EpisodeSpoilerSettings) -> Bool {
        settings.hidesImage(unwatched: isUnwatchedEpisode, isEpisodeStill: stillIsEpisodeStill)
    }

    func hidesOverview(_ settings: EpisodeSpoilerSettings) -> Bool {
        isEpisode && settings.hidesOverview(unwatched: isUnwatchedEpisode)
    }

    func enriched(with detail: TitleDetail) -> Self {
        guard detail.id == id else { return self }
        let usedDetailBackdrop = stillURL == nil
        return Self(
            id: id,
            title: title.isEmpty ? detail.title : title,
            seasonNumber: detail.seasonNumber ?? seasonNumber,
            episodeNumber: detail.episodeNumber ?? episodeNumber,
            episodeNumberEnd: episodeNumberEnd,
            stillURL: stillURL ?? detail.backdropURL,
            overview: overview.isEmpty ? detail.overview : overview,
            runtimeSeconds: runtimeSeconds ?? detail.runtimeMinutes.map { Double($0) * 60 },
            seriesTitle: detail.seriesTitle,
            isEpisode: detail.isEpisode,
            stillIsEpisodeStill: usedDetailBackdrop
                ? detail.backdropIsEpisodeStill : stillIsEpisodeStill,
            isPlayed: detail.rollup?.played ?? isPlayed,
            isInProgress: detail.rollup?.isInProgress ?? isInProgress,
            positionSeconds: detail.rollup?.positionSeconds ?? positionSeconds,
            seriesID: detail.seriesID ?? seriesID)
    }

    /// How the episode is numbered: `S1 E2`, or `S1 E2–E3` for a multi-episode
    /// row that plays more than one.
    var numbering: String {
        guard let end = episodeNumberEnd, end > episodeNumber else {
            return "S\(seasonNumber) E\(episodeNumber)"
        }
        return "S\(seasonNumber) E\(episodeNumber)–E\(end)"
    }
}

/// When the playing-next card shows, following Silo's documented Next Up
/// contract (`docs/settings-api.md` §Next Up):
///
/// - `playback.next_up_prompt_seconds` is how many seconds before the end of
///   the file the card opens. It counts from the file's end, never from a
///   credits marker; `0` ("At end") opens it only when playback ends.
/// - The card is shown whenever the playhead is inside that window: forward
///   playback entering it, and a seek or resume that lands inside it, both
///   show the card at once (the Apple and web clients' reading of the
///   contract). Seeking back before the window hides it again.
/// - `playback.next_up_enabled` false turns the card, countdown and automatic
///   advance off entirely.
nonisolated enum PlayingNextTrigger {
    /// The source position at which the prompt window begins for an item of
    /// `duration` seconds and the profile's `promptSeconds` lead.
    ///
    /// `promptSeconds == 0` ("At end") has no window before the end: the
    /// threshold is the end of the file itself.
    static func promptStart(duration: Double, promptSeconds: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        let lead = promptSeconds.isFinite ? min(max(promptSeconds, 0), duration) : 0
        return duration - lead
    }

    /// Whether a position is inside the prompt window: at or past the prompt
    /// start and not yet at (or past) the end of the file.
    ///
    /// `promptSeconds == 0` has no window: the card opens at the end of the
    /// file itself, never before it.
    static func isInWindow(position: Double, duration: Double, promptSeconds: Double) -> Bool {
        guard duration.isFinite, duration > 0, position.isFinite, promptSeconds > 0 else { return false }
        let start = promptStart(duration: duration, promptSeconds: promptSeconds)
        return position >= start && position < duration
    }
}

/// What is after the current item, from Silo's own progress and episode data.
nonisolated enum PlayingNextPlanner {
    /// The item the profile is expected to play next, from the profile's
    /// in-progress list (`listProgress`): the first in-progress entry other
    /// than the one playing whose stored position is a meaningful resume point
    /// (past the start grace and not within the end guard of the runtime).
    ///
    /// `listProgress`'s own order is the profile's most recent change first,
    /// so this is the documented "last watched next" reading of Silo's data.
    static func nextFromProgress(
        entries: [ProgressEntry],
        excluding itemID: String
    ) -> ProgressEntry? {
        entries.first { entry in
            guard entry.mediaItemID != itemID, !entry.completed else { return false }
            return PlaybackResumePoint.position(
                entry.positionSeconds, duration: entry.durationSeconds) != nil
        }
    }

    /// The episode after the current one in the series' canonical order, built
    /// from the same rules the series page uses: `PlaybackResolver` ordering,
    /// unavailable episodes skipped, multi-episode rows consumed whole, and Specials
    /// never following a regular episode.
    ///
    /// - Parameters:
    ///   - currentEpisodeID: the episode playing now.
    ///   - episodes: every episode of the series the profile can see, with each
    ///     one's watch state.
    static func nextEpisode(
        after currentEpisodeID: String,
        episodes: [EpisodeSummary]
    ) -> EpisodeSummary? {
        let ordered = PlaybackResolver.canonicalOrder(episodes.map { $0.candidate() })
        guard let current = PlaybackResolver.locate(currentEpisodeID, in: ordered) else {
            return nil
        }
        guard let next = PlaybackResolver.nextPlayable(after: current, in: ordered) else {
            return nil
        }
        return orderedEpisode(matching: next, in: episodes) ?? firstEpisode(matching: next, in: episodes)
    }

    private static func orderedEpisode(
        matching candidate: PlaybackEpisodeCandidate,
        in episodes: [EpisodeSummary]
    ) -> EpisodeSummary? {
        episodes.first { $0.id == candidate.id }
    }

    private static func firstEpisode(
        matching candidate: PlaybackEpisodeCandidate,
        in episodes: [EpisodeSummary]
    ) -> EpisodeSummary? {
        episodes.first { candidate.plays($0.id) }
    }

    /// The next item when it comes from a series' next episode: the episode
    /// listing's own facts (still, title, numbering, runtime) when the episode
    /// is in the listing, otherwise the bare id the queue named.
    static func resolveItem(
        episodeID: String,
        episodes: [EpisodeSummary],
        isEpisode: Bool
    ) -> PlayingNextItem {
        if let summary = episodes.first(where: { $0.id == episodeID }) {
            return PlayingNextItem(
                id: summary.id,
                title: summary.title,
                seasonNumber: summary.seasonNumber,
                episodeNumber: summary.episodeNumber,
                episodeNumberEnd: summary.episodeNumberEnd,
                stillURL: summary.stillURL,
                overview: summary.overview,
                runtimeSeconds: summary.runtimeMinutes > 0
                    ? Double(summary.runtimeMinutes) * 60
                    : nil,
                isEpisode: true,
                stillIsEpisodeStill: summary.stillIsEpisodeStill,
                isPlayed: summary.progress?.played ?? false,
                isInProgress: summary.progress?.isInProgress ?? false,
                positionSeconds: summary.progress?.positionSeconds)
        }
        return PlayingNextItem(
            id: episodeID,
            title: "",
            seasonNumber: 0,
            episodeNumber: 0,
            episodeNumberEnd: nil,
            stillURL: nil,
            overview: "",
            runtimeSeconds: nil,
            isEpisode: isEpisode)
    }
}

/// What the playing-next system asks of Silo for the current playback.
nonisolated protocol PlayingNextReading: Sendable {
    /// `getCatalogItem` for a queued episode outside the current season or a sparse listing.
    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail
    /// `listSeasonEpisodes` for one season of a series.
    func seasonEpisodes(seriesID: String, season: Int, scope: ProfileScope) async throws -> [EpisodeSummary]
    /// `listProgress` for the profile's in-progress items, most recent first.
    func inProgress(scope: ProfileScope) async throws -> [ProgressEntry]
}

extension HomeClient: PlayingNextReading {
    func seasonEpisodes(seriesID: String, season: Int, scope: ProfileScope) async throws -> [EpisodeSummary] {
        var components = URLComponents(
            url: TitleRequestURL.episodes(seriesID: seriesID, season: season, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        if let width = Self.episodeStillWidth {
            components?.queryItems = [URLQueryItem(name: "still_width", value: String(width))]
        }
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let list = try await get(url, scope: scope, decoding: EpisodeList.self)
        return list.items
    }

    func inProgress(scope: ProfileScope) async throws -> [ProgressEntry] {
        var components = URLComponents(
            url: TitleRequestURL.progress(baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "status", value: "in_progress"),
            URLQueryItem(name: "limit", value: "20")
        ]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: ProgressCollection.self)
        return page.items
    }
}

/// The queue identifies the actual playback target, even when a season
/// listing would suggest a different episode. Metadata never changes it.
nonisolated struct PlayingNextLoader: Sendable {
    let reader: any PlayingNextReading

    func load(
        request: PlaybackRequest,
        scope: ProfileScope
    ) async -> (item: PlayingNextItem, isEpisode: Bool)? {
        if let id = request.nextInQueue() {
            let episodes = await currentEpisodes(for: request, scope: scope)
            return (await details(for: id, episodes: episodes, isEpisode: true, scope: scope), true)
        }
        if let seriesID = request.seriesID, let season = request.seasonNumber,
           let next = await successor(after: request.itemID, seriesID: seriesID, season: season, scope: scope) {
            return (
                await details(for: next.id, episodes: [next], isEpisode: true, scope: scope),
                true
            )
        }
        guard !Task.isCancelled else { return nil }
        guard let progress = try? await reader.inProgress(scope: scope),
              let next = PlayingNextPlanner.nextFromProgress(entries: progress, excluding: request.itemID)
        else { return nil }
        return (await details(for: next.mediaItemID, episodes: [], isEpisode: false, scope: scope), false)
    }

    private func currentEpisodes(for request: PlaybackRequest, scope: ProfileScope) async -> [EpisodeSummary] {
        guard let seriesID = request.seriesID, let season = request.seasonNumber else { return [] }
        return (try? await reader.seasonEpisodes(seriesID: seriesID, season: season, scope: scope)) ?? []
    }

    /// Direct starts and season-only queues may have no remaining IDs.
    func successor(after id: String, seriesID: String, season: Int, scope: ProfileScope) async -> EpisodeSummary? {
        guard let episodes = try? await reader.seasonEpisodes(seriesID: seriesID, season: season, scope: scope),
              episodes.contains(where: { $0.id == id }) else { return nil }
        if let next = PlayingNextPlanner.nextEpisode(after: id, episodes: episodes) { return next }
        guard !Task.isCancelled, season >= 0, season < Int.max,
              let following = try? await reader.seasonEpisodes(seriesID: seriesID, season: season + 1, scope: scope)
        else { return nil }
        return PlayingNextPlanner.nextEpisode(after: id, episodes: episodes + following)
    }

    func details(
        for id: String,
        episodes: [EpisodeSummary],
        isEpisode: Bool,
        scope: ProfileScope
    ) async -> PlayingNextItem {
        let item = PlayingNextPlanner.resolveItem(
            episodeID: id, episodes: episodes, isEpisode: isEpisode)
        guard item.title.isEmpty || item.overview.isEmpty || item.stillURL == nil,
              !Task.isCancelled,
              let detail = try? await reader.item(itemID: id, scope, posterWidth: nil, backdropWidth: nil)
        else { return item }
        return item.enriched(with: detail)
    }
}
