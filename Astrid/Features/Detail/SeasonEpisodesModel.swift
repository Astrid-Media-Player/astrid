//
//  SeasonEpisodesModel.swift
//  Astrid
//

import Foundation
import Observation

/// The episodes of the season a person opened on a series page.
///
/// One season is shown at a time, as a series page does: picking a season reads
/// its episodes and keeps them, so going back to it costs nothing. The page
/// itself reads every season's episodes for the series Play state, so when it
/// already has them this model uses them without a second request.
@MainActor
@Observable
final class SeasonEpisodesModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    /// The season whose episodes are shown, when one is open.
    private(set) var openSeason: Int?
    private(set) var loading: Loading = .idle
    private(set) var episodes: [EpisodeSummary] = []
    /// Episodes whose watched write is in flight, so a second press waits for
    /// the first to land.
    private(set) var pendingWatchedIDs: Set<String> = []
    /// The last thing a watched change reported, cleared by the view once shown.
    var toast: TitleDetailModel.Toast?
    /// Called after an episode's watched state changed on the server, so the
    /// series page can bring its seasons, play state and counts in line.
    @ObservationIgnored var onWatchedChanged: (@MainActor (String, Bool) -> Void)?

    let seriesID: String
    /// The series' own title, stamped onto every episode row read here so a
    /// row never loses the show it belongs to.
    let seriesTitle: String
    let seasons: [SeasonSummary]

    @ObservationIgnored private let client: any TitleReading
    @ObservationIgnored private let watchedWriter: (any WatchedWriting)?
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    /// Episodes the page has already read, keyed by season number. Absent for
    /// a page that does not pre-read them.
    @ObservationIgnored private let prefetched: @MainActor () -> [Int: [EpisodeSummary]]
    /// Episodes already read, by season number.
    @ObservationIgnored private var cache: [Int: [EpisodeSummary]] = [:]

    init(
        client: any TitleReading,
        seriesID: String,
        seriesTitle: String = "",
        seasons: [SeasonSummary],
        scope: @escaping @MainActor () async -> ProfileScope?,
        prefetched: @escaping @MainActor () -> [Int: [EpisodeSummary]] = { [:] },
        watchedWriter: (any WatchedWriting)? = nil
    ) {
        self.client = client
        self.seriesID = seriesID
        self.seriesTitle = seriesTitle
        self.seasons = seasons
        self.scope = scope
        self.prefetched = prefetched
        self.watchedWriter = watchedWriter ?? (client as? any WatchedWriting)
    }

    /// Whether a season's episodes are on screen.
    func isOpen(_ season: SeasonSummary) -> Bool { openSeason == season.seasonNumber }

    /// Opens a season, reading its episodes the first time. Opening the season
    /// already open closes the listing.
    func toggle(_ season: SeasonSummary) async {
        if openSeason == season.seasonNumber {
            close()
            return
        }
        openSeason = season.seasonNumber
        if let cached = cache[season.seasonNumber] {
            episodes = cached
            loading = .loaded
            return
        }
        if let seeded = prefetched()[season.seasonNumber] {
            cache[season.seasonNumber] = seeded
            episodes = seeded
            loading = .loaded
            return
        }
        await fetch(season.seasonNumber)
    }

    /// Closes the listing.
    func close() {
        openSeason = nil
        episodes = []
        loading = .idle
    }

    /// Tries a failed season again.
    func retry() async {
        guard let season = openSeason else { return }
        cache[season] = nil
        await fetch(season)
    }

    /// Replaces cached episodes and the shown list with the page's fresh
    /// copy after a watched change or playback refresh, so a reopened or open
    /// season never shows stale progress.
    func applyFreshEpisodes(from lists: [Int: [EpisodeSummary]]) {
        cache = lists
        guard let openSeason else { return }
        if let list = lists[openSeason] {
            episodes = list
            loading = .loaded
        }
    }

    /// Marks one episode watched or unwatched through the documented
    /// `markWatched` / `unmarkWatched` operation, then updates the listing at
    /// once so the row reflects the change without waiting for a page reload.
    ///
    /// The server's answer is final: a refused write leaves the episode as it
    /// was and says what happened. The change reaches the rest of the series
    /// page through `onWatchedChanged`.
    func setWatched(_ watched: Bool, episodeID: String) async {
        guard let writer = watchedWriter, !pendingWatchedIDs.contains(episodeID) else { return }
        guard let current = episodes.first(where: { $0.id == episodeID }) else { return }
        guard current.isPlayed != watched else { return }
        pendingWatchedIDs.insert(episodeID)
        defer { pendingWatchedIDs.remove(episodeID) }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            try await writer.setWatched(watched, itemID: episodeID, scope)
            applyWatched(watched, episodeID: episodeID)
            toast = watched ? .watched : .unwatched
            onWatchedChanged?(episodeID, watched)
        } catch {
            toast = .failed(LoadFailure.describe(error))
        }
    }

    /// Applies a confirmed watched change to the open season and its cache.
    ///
    /// Marking watched clears any resume position, so the episode can never be
    /// resumed from a position the server no longer holds; marking unwatched
    /// keeps the length it reported but drops the played flag.
    private func applyWatched(_ watched: Bool, episodeID: String) {
        func updated(_ list: [EpisodeSummary]) -> [EpisodeSummary] {
            list.map { episode in
                guard episode.id == episodeID else { return episode }
                let progress = EpisodeProgress(
                    played: watched,
                    isInProgress: false,
                    positionSeconds: nil,
                    durationSeconds: episode.progress?.durationSeconds)
                return episode.replacingProgress(progress)
            }
        }
        for number in cache.keys {
            if let list = cache[number] { cache[number] = updated(list) }
        }
        if let openSeason, let fresh = cache[openSeason] {
            episodes = fresh
        } else {
            episodes = updated(episodes)
        }
    }

    private func fetch(_ seasonNumber: Int) async {
        loading = .loading
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            var list = try await client.episodes(seriesID: seriesID, season: seasonNumber, scope)
            // The episode list carries no series name; the page supplies it to
            // every row it shows.
            if !seriesTitle.isEmpty {
                for index in list.indices { list[index].seriesTitle = seriesTitle }
            }
            cache[seasonNumber] = list
            // The season may have been switched while this read was in flight;
            // only show it if it is still the one open.
            guard openSeason == seasonNumber else { return }
            episodes = list
            loading = .loaded
            HomeLog.episodesLoaded(series: seriesID, season: seasonNumber, count: list.count)
        } catch {
            guard openSeason == seasonNumber else { return }
            loading = .failed(LoadFailure.describe(error))
        }
    }
}
