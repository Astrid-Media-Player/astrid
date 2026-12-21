//
//  TitleDetailModel+Episodes.swift
//  Astrid
//
//  Per-episode personal-list state and writes for the title page: favourite
//  and watchlist membership read per episode (the season listing carries no
//  such flags), plus marking one episode watched, favourite or on the
//  watchlist.
//

import Foundation

extension TitleDetailModel {

    /// Re-reads the parent-series facts an episode page shows: its season's
    /// siblings for navigation and (when missing) the series content rating.
    /// Both reads are best-effort and never take the page down.
    func refreshEpisodeParentDetails(scope: ProfileScope) async {
        await loadEpisodeSeason(scope: scope)
        await inheritParentSeriesContentRating(scope: scope)
    }

    /// Reads the current episode's season from its parent series, so an
    /// episode page can navigate to its siblings. A failure leaves the page
    /// standing and keeps any list already loaded.
    func loadEpisodeSeason(scope: ProfileScope) async {
        guard let current = detail, current.isEpisode,
              let seriesID = current.seriesID, !seriesID.isEmpty,
              let seasonNumber = current.seasonNumber else { return }
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        guard let list = try? await client.episodes(
            seriesID: seriesID, season: seasonNumber, scope
        ) else { return }
        var stamped = list
        let seriesTitle = current.seriesTitle
        for index in stamped.indices {
            stamped[index].seriesTitle = seriesTitle
        }
        episodesBySeason[seasonNumber] = stamped
    }

    /// Rebuilds the displayed episode list from the cached season reads.
    func rebuildEpisodes() {
        let ordered = seasons.flatMap { season -> [TitleEpisode] in
            let list = episodesBySeason[season.seasonNumber] ?? []
            return list.map { episode in
                episode.titleEpisode(
                    seasonID: season.id,
                    lastActivity: activity.lastActivity(for: episode.id))
            }
        }
        episodes = ordered
        detail?.episodes = ordered
    }
    /// Reads favourite and watchlist membership for the loaded episodes, a few
    /// at a time. A failure leaves that flag unknown (false) rather than
    /// failing the page.
    func loadEpisodePersonalLists(_ episodes: [EpisodeSummary], scope: ProfileScope) async {
        guard let reader = client as? any EpisodePersonalListActing, !episodes.isEmpty else { return }
        let ids = episodes.map(\.id)
        var favorites: [String: Bool] = [:]
        var watchlist: [String: Bool] = [:]
        let perBatch = 6
        for start in stride(from: 0, to: ids.count, by: perBatch) {
            let batch = Array(ids[start..<min(start + perBatch, ids.count)])
            await withTaskGroup(of: (String, Bool, Bool).self) { group in
                for id in batch {
                    group.addTask {
                        async let favorite = try? reader.personalListMembership(favorites: true, itemID: id, scope)
                        async let listed = try? reader.personalListMembership(favorites: false, itemID: id, scope)
                        return await (id, favorite ?? false, listed ?? false)
                    }
                }
                for await (id, favorite, listed) in group {
                    favorites[id] = favorite
                    watchlist[id] = listed
                }
            }
        }
        episodeFavorites = favorites
        episodeWatchlist = watchlist
    }

    /// Marks one episode watched or unwatched through the documented
    /// `markWatched` / `unmarkWatched` operation, updating the season list at
    /// once so the row follows without a reload. The server's answer is final:
    /// a refused write leaves the episode as it was and reports why.
    @discardableResult
    func setEpisodeWatched(_ episodeID: String, watched: Bool) async -> Bool {
        guard !isApplyingAction else { return false }
        isApplyingAction = true
        defer { isApplyingAction = false }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return false
        }
        do {
            try await client.setWatched(watched, itemID: episodeID, scope)
            episodeWatchedChanged(episodeID, watched: watched)
            toast = watched ? .watched : .unwatched
            return true
        } catch {
            toast = .failed(Self.failure(for: error))
            return false
        }
    }

    /// Marks a whole season watched or unwatched through the documented
    /// `markWatched` / `unmarkWatched` operation (the route expands a season to
    /// its episodes), updating the season card and its loaded episodes at once
    /// so the page follows without a reload. The server's answer is final: a
    /// refused write leaves the season as it was and reports why.
    @discardableResult
    func setSeasonWatched(_ seasonID: String, watched: Bool) async -> Bool {
        guard !isApplyingAction else { return false }
        isApplyingAction = true
        defer { isApplyingAction = false }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return false
        }
        do {
            try await client.setWatched(watched, itemID: seasonID, scope)
            seasonWatchedChanged(seasonID, watched: watched)
            toast = watched ? .watched : .unwatched
            return true
        } catch {
            toast = .failed(Self.failure(for: error))
            return false
        }
    }

    /// Adds one episode to, or removes it from, the profile's favourites
    /// (`addFavorite` / `deleteFavorite` accept the episode's content id).
    func setEpisodeFavorite(_ episodeID: String, favorite: Bool) async {
        guard !isApplyingAction else { return }
        isApplyingAction = true
        defer { isApplyingAction = false }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            try await client.setFavorite(favorite, itemID: episodeID, scope)
            episodeFavorites[episodeID] = favorite
            toast = favorite ? .favoriteAdded : .favoriteRemoved
        } catch {
            toast = .failed(Self.failure(for: error))
        }
    }

    /// Adds one episode to, or removes it from, the profile's watchlist
    /// (`addWatchlistItem` / `removeWatchlistItem`). `itemID` is the episode's
    /// own content id: it never reaches the show or the season.
    func setEpisodeWatchlist(_ episodeID: String, inWatchlist: Bool) async {
        guard !isApplyingAction else { return }
        isApplyingAction = true
        defer { isApplyingAction = false }
        guard let scope = await scope() else {
            toast = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            guard let writer = client as? any EpisodePersonalListActing else {
                toast = .failed(LoadFailure(kind: .unreadable))
                return
            }
            try await writer.setWatchlist(inWatchlist, itemID: episodeID, scope)
            episodeWatchlist[episodeID] = inWatchlist
            // When this page is the episode itself, its own flag follows the
            // write without waiting for a re-read.
            if detail?.id == episodeID, var current = detail {
                current.viewerState = ViewerFlags(
                    played: current.viewerState.played,
                    isFavorite: current.viewerState.isFavorite,
                    inWatchlist: inWatchlist
                )
                detail = current
            }
            toast = inWatchlist ? .watchlistAdded : .watchlistRemoved
        } catch {
            toast = .failed(Self.failure(for: error))
        }
    }

}
