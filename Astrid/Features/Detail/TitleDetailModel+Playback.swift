//
//  TitleDetailModel+Playback.swift
//  Astrid
//

import Foundation

/// The title page's playback decisions and watched/favourite writes.
///
/// Every Play control on the page — the primary button, each season card and
/// each episode thumbnail — asks the shared `PlaybackResolver` here, so they
/// can never disagree about resuming, continuing or starting from the
/// beginning.
@MainActor
extension TitleDetailModel {
    // MARK: - Shared playback resolution

    /// What the primary Play button does for the open page (film, series or
    /// episode). A retained title can have metadata without a playable version.
    var playResolution: PlaybackResolution? {
        guard let detail else { return nil }
        if detail.hasMediaFile == false, detail.kind == "movie" || detail.isEpisode {
            return .unavailable(.noMediaFile)
        }
        return PlaybackResolver.resolve(
            selected: selectedItem(for: detail),
            episodes: episodes.filter(\.hasReadableFile).map(\.candidate),
            seasons: seasons.map(\.candidate),
            seriesWatched: detail.isSeries && isSeriesWatched)
    }

    /// What a season's Play control does: resume that season's incomplete
    /// episode, continue with its next unwatched one, or play it from its
    /// first episode. Never resumes an episode from another season.
    func playResolution(forSeason seasonNumber: Int) -> PlaybackResolution {
        PlaybackResolver.resolve(
            selected: .season(seriesID: itemID, seasonNumber: seasonNumber),
            episodes: episodes.filter { $0.seasonNumber == seasonNumber && $0.hasReadableFile }.map(\.candidate),
            seasons: seasons.filter { $0.seasonNumber == seasonNumber }.map(\.candidate),
            seriesWatched: false)
    }

    /// What an episode thumbnail's Play button does: this episode's own state
    /// decides — incomplete resumes, unwatched or completed starts fresh —
    /// and the choice is never redirected to another episode.
    func playResolution(forEpisode episodeID: String) -> PlaybackResolution {
        guard episodes.contains(where: { $0.id == episodeID && $0.hasReadableFile }) else {
            return .unavailable(.episodeNotFound)
        }
        return PlaybackResolver.resolve(
            selected: .episode(itemID: episodeID),
            episodes: episodes.filter(\.hasReadableFile).map(\.candidate),
            seasons: seasons.map(\.candidate),
            intent: .playSelectedEpisode(episodeID))
    }

    /// The episodes of one season as the season listing shows them.
    func episodeList(forSeason seasonNumber: Int) -> [EpisodeSummary] {
        episodesBySeason[seasonNumber] ?? []
    }

    /// The cached episode lists with the series title filled in on every row,
    /// for a season model that shares them.
    func episodesBySeason(forSeriesTitle seriesTitle: String) -> [Int: [EpisodeSummary]] {
        episodesBySeason.mapValues { list in
            list.map { episode in
                var episode = episode
                if episode.seriesTitle.isEmpty { episode.seriesTitle = seriesTitle }
                return episode
            }
        }
    }

    private func selectedItem(for detail: TitleDetail) -> PlaybackSelectedItem {
        switch detail.kind {
        case "series": .series(itemID: detail.id)
        case "season":
            .season(seriesID: detail.seriesID ?? detail.id, seasonNumber: detail.seasonNumber ?? 0)
        case "episode": .episode(itemID: detail.id)
        default: .movie(itemID: detail.id)
        }
    }

    /// Marks the title watched or unwatched.
    ///
    /// For a series the contract's watched route takes the series' own id, so
    /// the server rolls it up across the episodes; the page then reflects what
    /// was asked for rather than waiting to re-read every episode. Marking a
    /// series watched also clears every episode's resume state locally: an
    /// explicit rewatch starts from episode 1 and must not silently resume an
    /// old episode.
    @discardableResult
    func setWatched(_ watched: Bool) async -> Bool {
        guard var current = detail, beginTitleAction() else { return false }
        defer { endTitleAction() }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return false
        }
        do {
            try await client.setWatched(watched, itemID: itemID, scope)
            current.viewerState = ViewerFlags(
                played: watched,
                isFavorite: current.viewerState.isFavorite,
                inWatchlist: current.viewerState.inWatchlist
            )
            if current.isSeries || current.kind == "season" {
                current.rollup = WatchRollup(
                    played: watched,
                    watchedCount: watched ? (current.rollup?.watchedCount ?? 0) : current.rollup?.watchedCount,
                    unplayedCount: watched ? 0 : current.rollup?.unplayedCount,
                    inProgressCount: watched ? 0 : current.rollup?.inProgressCount)
            } else {
                current.rollup = WatchRollup(
                    played: watched,
                    watchedCount: current.rollup?.watchedCount,
                    unplayedCount: current.rollup?.unplayedCount,
                    inProgressCount: current.rollup?.inProgressCount,
                    isInProgress: watched ? false : current.rollup?.isInProgress,
                    positionSeconds: watched ? nil : current.rollup?.positionSeconds,
                    durationSeconds: current.rollup?.durationSeconds,
                    lastFileID: current.rollup?.lastFileID)
            }
            detail = current
            if current.isSeries {
                seasons = seasons.map { season in
                    var season = season
                    season.isPlayed = watched
                    season.rollup = WatchRollup(
                        played: watched,
                        watchedCount: watched ? season.episodeCount : 0,
                        unplayedCount: watched ? 0 : season.episodeCount,
                        inProgressCount: 0)
                    return season
                }
                markEpisodes(played: watched)
            }
            watchedRevision += 1
            toast = watched ? .watched : .unwatched
            // Re-read in the background so the page keeps the server's exact
            // counts and any cleared resume positions.
            if current.isSeries {
                Task { [weak self] in await self?.refreshPlaybackState() }
            }
            return true
        } catch {
            toast = .failed(Self.failure(for: error))
            return false
        }
    }

    /// Applies a watched change to every cached episode locally: marked
    /// watched clears its resume position (so it can never resume); marked
    /// unwatched clears the played flag.
    private func markEpisodes(played: Bool) {
        for (number, list) in episodesBySeason {
            episodesBySeason[number] = list.map { episode in
                var episode = episode
                let progress = EpisodeProgress(
                    played: played,
                    isInProgress: false,
                    positionSeconds: nil,
                    durationSeconds: episode.progress?.durationSeconds)
                episode = episode.replacingProgress(progress)
                return episode
            }
        }
        rebuildEpisodes()
    }

    /// Adds or removes the title from favourites.
    func setFavorite(_ favorite: Bool) async {
        guard var current = detail, beginTitleAction() else { return }
        defer { endTitleAction() }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            try await client.setFavorite(favorite, itemID: itemID, scope)
            current.viewerState = ViewerFlags(
                played: current.viewerState.played,
                isFavorite: favorite,
                inWatchlist: current.viewerState.inWatchlist
            )
            detail = current
            toast = favorite ? .favoriteAdded : .favoriteRemoved
        } catch {
            toast = .failed(Self.failure(for: error))
        }
    }

    /// Whether the title this page shows is on the profile's watchlist.
    ///
    /// The server's own flag from the item read is the source of truth: it is
    /// what the page opens on, and a write answered by the server updates it.
    /// For an episode page the flag is the episode's own, so the page and its
    /// series page act on the same item.
    var isInWatchlist: Bool {
        detail?.viewerState.inWatchlist ?? false
    }

    /// Adds or removes the title this page shows from the watchlist
    /// (`addWatchlistItem` / `removeWatchlistItem`, keyed by the title's own
    /// content id, so an episode page acts on the episode, a series page on
    /// the series and a film page on the film).
    ///
    /// The write is the documented one-item operation; the flag changes only
    /// after the server accepts it, so a refused write leaves the button as
    /// it was and reports why.
    func setWatchlist(_ inWatchlist: Bool) async {
        guard var current = detail, beginTitleAction() else { return }
        defer { endTitleAction() }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            try await client.setWatchlist(inWatchlist, itemID: current.id, scope)
            current.viewerState = ViewerFlags(
                played: current.viewerState.played,
                isFavorite: current.viewerState.isFavorite,
                inWatchlist: inWatchlist
            )
            detail = current
            if current.isEpisode || episodeWatchlist[current.id] != nil {
                episodeWatchlist[current.id] = inWatchlist
            }
            toast = inWatchlist ? .watchlistAdded : .watchlistRemoved
        } catch {
            toast = .failed(Self.failure(for: error))
        }
    }

    /// Whether this series page's season listing holds `episodeID`. A page for
    /// a film or an episode lists no episodes of its own.
    func listsEpisode(_ episodeID: String) -> Bool {
        episodesBySeason.values.contains { list in list.contains { $0.id == episodeID } }
            || episodeWatchlist[episodeID] != nil
    }

    /// Applies a watchlist change the server confirmed for `itemID` to this
    /// page's cached state, when this page shows that item: the page's own
    /// title, or an episode in its season listing. Used by the session so an
    /// episode's own page and its series page never disagree after one of
    /// them toggles the episode.
    ///
    /// Returns whether this page was changed.
    @discardableResult
    func applyConfirmedWatchlist(_ inWatchlist: Bool, itemID: String) -> Bool {
        var changed = false
        if detail?.id == itemID, let current = detail {
            detail = withViewerWatchlist(current, inWatchlist: inWatchlist)
            changed = true
        }
        // Only a page whose season listing holds this episode keeps a
        // per-episode flag: a series page never adopts an unrelated item.
        if listsEpisode(itemID), episodeWatchlist[itemID] != inWatchlist {
            episodeWatchlist[itemID] = inWatchlist
            changed = true
        }
        return changed
    }

    /// The same detail with its watchlist flag replaced (for a write answered
    /// by the server).
    private func withViewerWatchlist(_ detail: TitleDetail, inWatchlist: Bool) -> TitleDetail {
        var copy = detail
        copy.viewerState = ViewerFlags(
            played: detail.viewerState.played,
            isFavorite: detail.viewerState.isFavorite,
            inWatchlist: inWatchlist
        )
        return copy
    }

    /// Applies a favourites change the server confirmed for `itemID` to this
    /// page's cached state, when this page shows that item: the page's own
    /// title, or an episode in its season listing. Used by the session so an
    /// episode's own page and its series page never disagree after one of
    /// them toggles the episode's favourite flag.
    ///
    /// Returns whether this page was changed.
    @discardableResult
    func applyConfirmedFavorite(_ isFavorite: Bool, itemID: String) -> Bool {
        var changed = false
        if detail?.id == itemID, let current = detail {
            detail = withViewerFavorite(current, isFavorite: isFavorite)
            changed = true
        }
        if listsEpisode(itemID), episodeFavorites[itemID] != isFavorite {
            episodeFavorites[itemID] = isFavorite
            changed = true
        }
        return changed
    }

    /// The same detail with its favourite flag replaced (for a write answered
    /// by the server).
    private func withViewerFavorite(_ detail: TitleDetail, isFavorite: Bool) -> TitleDetail {
        var copy = detail
        copy.viewerState = ViewerFlags(
            played: detail.viewerState.played,
            isFavorite: isFavorite,
            inWatchlist: detail.viewerState.inWatchlist
        )
        return copy
    }

}
