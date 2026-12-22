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
    /// Reads favourite and watchlist membership for the loaded episodes.
    ///
    /// When the server advertises `items_batch`, one batch request per 100
    /// episodes carries each item's viewer state (`user_state`), replacing
    /// two membership requests per episode. Older servers keep the
    /// single-item membership reads. A failure leaves that flag unknown
    /// (false) rather than failing the page.
    func loadEpisodePersonalLists(_ episodes: [EpisodeSummary], scope: ProfileScope) async {
        guard !episodes.isEmpty else { return }
        let ids = episodes.map(\.id)
        if let reader = client as? any CatalogBatchReading,
           await supportsCatalogItemsBatch(reader, scope: scope),
           let result = try? await reader.catalogItemsBatch(ids, libraryID: nil, scope) {
            applyEpisodePersonalLists(from: result, requestedIDs: ids)
            return
        }
        guard let reader = client as? any EpisodePersonalListActing else { return }
        await loadEpisodePersonalListsIndividually(ids, reader: reader, scope: scope)
    }

    /// Reads `getCatalogSearchCapabilities` once for this page and returns
    /// whether the server serves `getCatalogItemsBatch`.
    private func supportsCatalogItemsBatch(
        _ reader: any CatalogBatchReading, scope: ProfileScope
    ) async -> Bool {
        if let catalogItemsBatchSupported { return catalogItemsBatchSupported }
        let supported: Bool
        do {
            supported = try await reader.catalogSearchCapabilities(scope).itemsBatch
        } catch {
            supported = false
        }
        catalogItemsBatchSupported = supported
        return supported
    }

    /// Applies the cards' viewer state to every requested episode. Ids the
    /// server put in `missing_ids` (absent, inaccessible or failed) keep the
    /// unknown/false default; accessible cards are never dropped because a
    /// sibling id was missing.
    private func applyEpisodePersonalLists(
        from result: CatalogItemsBatchResult, requestedIDs: [String]
    ) {
        let requested = Set(requestedIDs)
        var favorites: [String: Bool] = [:]
        var watchlist: [String: Bool] = [:]
        for id in requestedIDs {
            favorites[id] = false
            watchlist[id] = false
        }
        for card in result.items where requested.contains(card.id) {
            favorites[card.id] = card.userState?.isFavorite ?? false
            watchlist[card.id] = card.userState?.inWatchlist ?? false
        }
        episodeFavorites = favorites
        episodeWatchlist = watchlist
    }

    /// The single-item membership path for servers without `items_batch`.
    private func loadEpisodePersonalListsIndividually(
        _ ids: [String], reader: any EpisodePersonalListActing, scope: ProfileScope
    ) async {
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
