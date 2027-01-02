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

/// Outcome of trying the catalog batch path for episode personal-list flags.
private enum EpisodePersonalListsReadOutcome {
    case flags(favorites: [String: Bool], watchlist: [String: Bool])
    case unavailable
    case cancelled
}

extension TitleDetailModel {

    /// Re-reads the parent-series facts an episode page shows: its season's
    /// siblings for navigation and (when missing) the series content rating.
    /// Both reads are best-effort and never take the page down.
    func refreshEpisodeParentDetails(scope: ProfileScope) async {
        await loadEpisodeSeason(scope: scope)
        await inheritParentSeriesContentRating(scope: scope)
    }

    /// Reads the current episode's season from its parent series, so an
    /// episode page can navigate to its siblings. Only transient failures
    /// may leave a previous listing in place.
    func loadEpisodeSeason(scope: ProfileScope) async {
        guard let current = detail, current.isEpisode,
              let seriesID = current.seriesID, !seriesID.isEmpty,
              let seasonNumber = current.seasonNumber else { return }
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        async let group = try? client.season(seriesID: seriesID, number: seasonNumber, scope)
        let previous = episodesBySeason[seasonNumber] ?? []
        do {
            var stamped = try await client.episodes(seriesID: seriesID, season: seasonNumber, scope)
            for index in stamped.indices {
                stamped[index].seriesTitle = current.seriesTitle
            }
            let currentList = episodesBySeason[seasonNumber] ?? []
            episodesBySeason[seasonNumber] = reconcileEpisodeWatchedProgress(
                fresh: stamped, previous: previous, current: currentList).episodes
        } catch {
            if Self.isAccessRefusal(error) { episodesBySeason[seasonNumber] = nil }
        }
        let summary = await group
        if !Task.isCancelled, detail?.id == current.id, detail?.seasonNumber == seasonNumber {
            detail?.episodeGroup = summary
        }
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
    /// single-item membership reads. A failed chunk falls back individually
    /// only for its ids, and `missing_ids` leave that flag unknown (false)
    /// rather than failing the page. Cancellation stops the read without
    /// caching a capability failure or falling back to more requests.
    func loadEpisodePersonalLists(_ episodes: [EpisodeSummary], scope: ProfileScope) async {
        guard !episodes.isEmpty, !Task.isCancelled else { return }
        let ids = episodes.map(\.id)
        let previousFavorites = episodeFavorites
        let previousWatchlist = episodeWatchlist
        switch await loadEpisodePersonalListsBatch(ids, scope: scope) {
        case .cancelled:
            return
        case .flags(let favorites, let watchlist):
            guard !Task.isCancelled else { return }
            commitEpisodePersonalLists(
                favorites: favorites, watchlist: watchlist,
                previousFavorites: previousFavorites, previousWatchlist: previousWatchlist)
            return
        case .unavailable:
            break
        }
        guard let reader = client as? any EpisodePersonalListActing, !Task.isCancelled else { return }
        let flags = await loadEpisodePersonalListsIndividually(ids, reader: reader, scope: scope)
        guard !Task.isCancelled else { return }
        commitEpisodePersonalLists(
            favorites: flags.favorites, watchlist: flags.watchlist,
            previousFavorites: previousFavorites, previousWatchlist: previousWatchlist)
    }

    /// Tries the batch path. Failure or an older server leaves the caller to
    /// run the single-item path; cancellation stops the whole read.
    private func loadEpisodePersonalListsBatch(
        _ ids: [String], scope: ProfileScope
    ) async -> EpisodePersonalListsReadOutcome {
        guard let reader = client as? any CatalogBatchReading else { return .unavailable }
        let availability = await supportsCatalogItemsBatch(reader, scope: scope)
        guard let supported = availability else { return .cancelled }
        guard supported, !Task.isCancelled else { return supported ? .cancelled : .unavailable }
        do {
            let result = try await catalogItemsBatch(reader, ids: ids, scope: scope)
            guard !Task.isCancelled else { return .cancelled }
            var favorites = Self.emptyFlags(ids)
            var watchlist = Self.emptyFlags(ids)
            Self.apply(
                result.items, requested: Set(ids),
                favorites: &favorites, watchlist: &watchlist)
            if !result.failedIDs.isEmpty {
                guard let fallback = client as? any EpisodePersonalListActing else {
                    return .flags(favorites: favorites, watchlist: watchlist)
                }
                let failed = await loadEpisodePersonalListsIndividually(
                    result.failedIDs, reader: fallback, scope: scope)
                guard !Task.isCancelled else { return .cancelled }
                for id in result.failedIDs {
                    favorites[id] = failed.favorites[id] ?? false
                    watchlist[id] = failed.watchlist[id] ?? false
                }
            }
            return .flags(favorites: favorites, watchlist: watchlist)
        } catch {
            if Self.isCancellation(error) || Task.isCancelled { return .cancelled }
            return .unavailable
        }
    }

    /// Reads `getCatalogSearchCapabilities` once for this page and returns
    /// whether the server serves `getCatalogItemsBatch`. A failed read is not
    /// cached so a recovered server can still enable batching on a later
    /// refresh; cancellation returns nil without touching the cache. Overlapping
    /// refreshes share the in-flight capability request.
    private func supportsCatalogItemsBatch(
        _ reader: any CatalogBatchReading, scope: ProfileScope
    ) async -> Bool? {
        let state = catalogBatchState
        if let supported = state.supported { return supported }
        if let task = state.capabilityTask {
            let value = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            guard !Task.isCancelled else { return nil }
            return value
        }
        let task = Task { [state, reader, scope] () -> Bool? in
            guard !Task.isCancelled else { return nil }
            do {
                let supported = try await reader.catalogSearchCapabilities(scope).itemsBatch
                guard !Task.isCancelled else { return nil }
                state.supported = supported
                return supported
            } catch {
                if isCatalogBatchCancellation(error) || Task.isCancelled { return nil }
                return false
            }
        }
        state.capabilityTask = task
        let value = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if state.capabilityTask == task { state.capabilityTask = nil }
        guard !Task.isCancelled else { return nil }
        return value
    }

    /// Shares one in-flight batch read across overlapping refreshes of the
    /// same episode ids.
    private func catalogItemsBatch(
        _ reader: any CatalogBatchReading, ids: [String], scope: ProfileScope
    ) async throws -> CatalogItemsBatchResult {
        let state = catalogBatchState
        if let inFlight = state.batchTask, inFlight.ids == ids {
            return try await withTaskCancellationHandler {
                try await inFlight.task.value
            } onCancel: {
                inFlight.task.cancel()
            }
        }
        let task = Task { [reader, ids, scope] in
            try await reader.catalogItemsBatch(ids, libraryID: nil, scope)
        }
        state.batchTask = CatalogBatchReadState.InFlightBatch(ids: ids, task: task)
        defer {
            if state.batchTask?.task == task { state.batchTask = nil }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Applies the cards' viewer state to every requested episode. Ids the
    /// server put in `missing_ids` keep the unknown/false default; accessible
    /// cards are never dropped because a sibling id was missing.
    private static func apply(
        _ cards: [CatalogCard], requested: Set<String>,
        favorites: inout [String: Bool], watchlist: inout [String: Bool]
    ) {
        for card in cards where requested.contains(card.id) {
            favorites[card.id] = card.userState?.isFavorite ?? false
            watchlist[card.id] = card.userState?.inWatchlist ?? false
        }
    }

    private static func emptyFlags(_ ids: [String]) -> [String: Bool] {
        var flags: [String: Bool] = [:]
        flags.reserveCapacity(ids.count)
        for id in ids { flags[id] = false }
        return flags
    }

    /// Replaces the dictionaries with the fresh read, keeping any flag a
    /// confirmed local action changed while the read was in flight so a stale
    /// answer cannot revert the person's action.
    private func commitEpisodePersonalLists(
        favorites: [String: Bool], watchlist: [String: Bool],
        previousFavorites: [String: Bool], previousWatchlist: [String: Bool]
    ) {
        episodeFavorites = Self.reconciling(
            fresh: favorites, current: episodeFavorites, previous: previousFavorites)
        episodeWatchlist = Self.reconciling(
            fresh: watchlist, current: episodeWatchlist, previous: previousWatchlist)
    }

    private static func reconciling(
        fresh: [String: Bool], current: [String: Bool], previous: [String: Bool]
    ) -> [String: Bool] {
        var merged = fresh
        for (id, value) in current where previous[id] != value {
            merged[id] = value
        }
        return merged
    }

    /// The single-item membership path for servers without `items_batch`.
    private func loadEpisodePersonalListsIndividually(
        _ ids: [String], reader: any EpisodePersonalListActing, scope: ProfileScope
    ) async -> (favorites: [String: Bool], watchlist: [String: Bool]) {
        var favorites = Self.emptyFlags(ids)
        var watchlist = Self.emptyFlags(ids)
        guard !Task.isCancelled else { return (favorites, watchlist) }
        let perBatch = 6
        for start in stride(from: 0, to: ids.count, by: perBatch) {
            guard !Task.isCancelled else { break }
            let batch = Array(ids[start..<min(start + perBatch, ids.count)])
            await withTaskGroup(of: (String, Bool, Bool).self) { group in
                for id in batch {
                    group.addTask {
                        guard !Task.isCancelled else { return (id, false, false) }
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
        return (favorites, watchlist)
    }

    /// Marks one episode watched or unwatched through the documented
    /// `markWatched` / `unmarkWatched` operation, updating the season list at
    /// once so the row follows without a reload. The server's answer is final:
    /// a refused write leaves the episode as it was and reports why.
    @discardableResult
    func setEpisodeWatched(_ episodeID: String, watched: Bool) async -> Bool {
        let result = await performEpisodeWatched(episodeID, watched: watched)
        if let toast = result.toast { self.toast = toast }
        return result.changed
    }

    /// Runs the episode watched write and returns its own confirmed outcome
    /// and feedback without touching the shared `toast`, so overlapping
    /// episode actions keep independent replies.
    func performEpisodeWatched(_ episodeID: String, watched: Bool) async -> ActionResult {
        if let current = episodesBySeason.values.flatMap({ $0 }).first(where: { $0.id == episodeID }),
           current.isPlayed == watched {
            return ActionResult(changed: false, toast: nil)
        }
        guard beginEpisodeWatched(episodeID) else {
            return ActionResult(changed: false, toast: nil)
        }
        defer { endEpisodeWatched(episodeID) }
        guard let scope = await scope() else {
            return ActionResult(changed: false, toast: .failed(LoadFailure(kind: .signedOut)))
        }
        do {
            try await client.setWatched(watched, itemID: episodeID, scope)
            episodeWatchedChanged(episodeID, watched: watched)
            return ActionResult(changed: true, toast: watched ? .watched : .unwatched)
        } catch {
            return ActionResult(changed: false, toast: .failed(Self.failure(for: error)))
        }
    }

    /// Marks a whole season watched or unwatched through the documented
    /// `markWatched` / `unmarkWatched` operation (the route expands a season to
    /// its episodes), updating the season card and its loaded episodes at once
    /// so the page follows without a reload. The server's answer is final: a
    /// refused write leaves the season as it was and reports why.
    @discardableResult
    func setSeasonWatched(_ seasonID: String, watched: Bool) async -> Bool {
        guard beginTitleAction() else { return false }
        defer { endTitleAction() }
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
        guard beginTitleAction() else { return }
        defer { endTitleAction() }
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
        guard beginTitleAction() else { return }
        defer { endTitleAction() }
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
                current.viewerState.inWatchlist = inWatchlist
                detail = current
            }
            toast = inWatchlist ? .watchlistAdded : .watchlistRemoved
        } catch {
            toast = .failed(Self.failure(for: error))
        }
    }

}
