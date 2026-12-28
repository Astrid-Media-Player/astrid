//
//  WebSessionController+PlaybackStop.swift
//  Astrid
//
//  Continue Watching refreshes after playback. Two documented signals drive
//  it, mirroring Silo Web's playback-surface refresh:
//
//  * `playback.stopped` (this session): emitted once the stopped session's
//    `DELETE /playback/{session_id}` has settled, because the page the viewer
//    returned to read its watch state while the stop's final sample was still
//    on its way (`onSessionStopped` in Silo Web).
//  * `playback.progressChanged` (any client): Silo's `user_state.changed`
//    event on the session's events socket with `playback_stopped: true` — a
//    playback stop whose writes landed, from this Mac or another client
//    (`docs/realtime-api.md`, "Playback stop events").
//
//  Both only *notify* the frontend. The native Home and list caches are
//  invalidated in the same step so the frontend's re-read goes to the server
//  for current progress rather than to the pre-playback page.
//

import Foundation

extension WebSessionController {

    /// `playback.stopped`: a playback session's stop settled. The item's
    /// playback-derived data (Home rows — Continue Watching and Next Up — and
    /// the browsing listings that show progress) is stale from this moment.
    func playbackDidStop(_ request: PlaybackRequest?) {
        // What played on a TV channel leaves no progress behind.
        if request?.isBroadcast == true { return }
        if let request, request.isOfflinePlayback, !isServerUnavailable,
           let manager = playbackSourceResolver.downloadManager(),
           manager.pendingProgressCount > 0 {
            Task { [weak self] in
                await manager.flushPendingProgressForStop()
                guard let self else { return }
                self.playbackDidStop(
                    itemID: request.itemID, seriesID: request.seriesID)
            }
            return
        }
        playbackDidStop(itemID: request?.itemID, seriesID: request?.seriesID)
    }

    /// The same, for a caller that already holds the stopped item's ids.
    func playbackDidStop(itemID: String?, seriesID: String?) {
        invalidatePlaybackSurface()
        emitEvent(
            WebBridgeEvents.playbackStopped,
            WebPlaybackStoppedPayload(itemID: itemID, seriesID: seriesID)
        )
    }

    /// `user_state.changed` from the session events socket. A stop's finalized
    /// writes (`playback_stopped: true`) are forwarded to the frontend as
    /// `playback.progressChanged`, which re-reads the playback-derived
    /// surfaces — the same prompt refresh for playback stopped on another
    /// client. Ordinary progress (e.g. a periodic heartbeat or a progress
    /// sync) waits for the next connection renewal: the server emits
    /// those in bursts and each stop already arrives with its own signal.
    /// A title marked watched or unwatched refreshes the same surfaces, as do
    /// a history edit, a dismissed Home card and Not Interested. Favourites and
    /// the watchlist carry their new value.
    func handleUserStateChanged(_ change: UserStateChangedEvent) {
        switch change.change {
        case "watched", "history", "home_dismissal", "not_interested":
            scheduleUserStateRefresh(itemID: change.contentID)
            return
        case "favorite", "watchlist":
            adoptListChange(change)
            return
        default: break
        }
        guard change.change == "progress" else { return }
        guard change.playbackStopped else {
            catalogSync.hasUnseenProgress = true
            return
        }
        invalidatePlaybackSurface()
        emitEvent(
            WebBridgeEvents.playbackProgressChanged,
            WebPlaybackProgressChangedPayload(
                itemID: change.contentID, seriesID: change.seriesID, playbackStopped: true)
        )
    }

    /// Shows how far playback on another client has got. While this Mac plays,
    /// the progress may be its own, and its stop refreshes the same pages.
    func refreshUnseenProgress() {
        guard catalogSync.hasUnseenProgress, playback.model == nil else { return }
        playbackDidStop(itemID: nil, seriesID: nil)
    }

    /// This Mac's own writes come back as events too. They have already reached
    /// the open title, so only a value it does not show needs a refresh.
    private func adoptListChange(_ change: UserStateChangedEvent) {
        guard let itemID = change.contentID else { return scheduleUserStateRefresh(itemID: nil) }
        var shown = false
        var changed = false
        for model in titleModels.values where model.detail?.id == itemID || model.listsEpisode(itemID) {
            let flags = model.viewerFlags(of: itemID)
            if let value = change.isFavorite {
                shown = true
                changed = changed || flags.isFavorite != value
                model.applyConfirmedFavorite(value, itemID: itemID)
            }
            if let value = change.inWatchlist {
                shown = true
                changed = changed || flags.inWatchlist != value
                model.applyConfirmedWatchlist(value, itemID: itemID)
            }
        }
        favoritesDidChange()
        watchlistDidChange()
        if changed || !shown { scheduleUserStateRefresh(itemID: itemID) }
    }

    /// Silo sends one `watched` event per title, so a bulk mark arrives as a
    /// burst. The first event starts the wait and the rest share its refresh.
    private func scheduleUserStateRefresh(itemID: String?) {
        guard catalogSync.watchedRefreshTask == nil else { return }
        catalogSync.watchedRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: CatalogSyncState.watchedRefreshDelay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.catalogSync.watchedRefreshTask = nil
            if let itemID {
                self.watchedDidChange(itemID: itemID)
            } else {
                self.playbackDidStop(itemID: nil, seriesID: nil)
            }
        }
    }

    /// Drops the cached pages whose contents are derived from watch progress,
    /// so the next read (the frontend re-reads at once on the signals above)
    /// asks Silo for the current state instead of answering the pre-playback
    /// snapshot. Page models keep their current rows on screen until the fresh
    /// answer lands (`HomeModel.invalidate()`), and already-loaded title
    /// pages refresh their watch state in place (Play label, episode rows).
    func invalidatePlaybackSurface(excluding updatedTitle: TitleDetailModel? = nil) {
        catalogSync.hasUnseenProgress = false
        homeModel?.invalidate()
        libraryModels = [:]
        browseModels = [:]
        sectionModels = [:]
        forYouModel = nil
        catalogGridModels = [:]
        libraryCollectionsModels = [:]
        // Silo can hide watched titles from any server collection, including
        // its card count. Keep personal editors and their unsaved drafts.
        collectionsModel = nil
        collectionEditors = collectionEditors.filter { $0.value.isPersonal }
        libraryFilterOptions = [:]
        for model in titleModels.values where model !== updatedTitle {
            Task { await model.refreshPlaybackState() }
        }
    }
}
