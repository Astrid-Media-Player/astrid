//
//  WebSessionController+TitleActions.swift
//  Astrid
//
//  The title page's action dispatch (`title.actions`), taken out of
//  `WebSessionController+Browsing.swift` so that file stays within the lint
//  file-length limit while the action arms stay readable.
//

import Foundation

extension WebSessionController {

    /// The confirmed flag changes of one title action: the item id and the
    /// value the server accepted, absent when nothing changed (or the action
    /// is not a list write).
    struct TitleActionChanges {
        var watchlist: (itemID: String, value: Bool)?
        var favorite: (itemID: String, value: Bool)?
    }

    /// Runs one title action against the page's model and reports the
    /// confirmed watchlist/favourites changes.
    func applyTitleAction(
        _ type: String,
        fields: [String: WebJSON],
        itemID: String,
        to model: TitleDetailModel
    ) async throws -> TitleActionChanges {
        var changes = TitleActionChanges()
        var watchedItemID: String?
        switch type {
        case "watched":
            let value = try Self.boolField(fields, "value")
            if await model.setWatched(value) { watchedItemID = itemID }
        case "favorite":
            try await applyTitleFavorite(fields, itemID: itemID, to: model, changes: &changes)
        case "watchlist":
            try await applyTitleWatchlist(fields, itemID: itemID, to: model, changes: &changes)
        case "episodeWatched":
            let episodeID = try Self.stringField(fields, "episodeID")
            let value = try Self.boolField(fields, "value")
            if await model.setEpisodeWatched(episodeID, watched: value) { watchedItemID = episodeID }
        case "episodeFavorite":
            try await applyEpisodeFavorite(fields, changes: &changes, to: model)
        case "episodeWatchlist":
            try await applyEpisodeWatchlist(fields, changes: &changes, to: model)
        case "seasonWatched":
            let seasonID = try Self.stringField(fields, "seasonID")
            let value = try Self.boolField(fields, "value")
            if await model.setSeasonWatched(seasonID, watched: value) { watchedItemID = seasonID }
        default:
            throw WebBridgeError.invalidPayload("unknown title action \"\(type)\"")
        }
        if let watchedItemID, titleModels[itemID] === model {
            watchedDidChange(itemID: watchedItemID, excluding: model)
        }
        return changes
    }

    /// The action already updated its own page. Ask Home for Silo's new
    /// Continue Watching and Next Up rows, even while Home is off screen.
    func watchedDidChange(itemID: String, excluding updatedTitle: TitleDetailModel? = nil) {
        invalidatePlaybackSurface(excluding: updatedTitle)
        emitEvent(WebBridgeEvents.titleChanged, WebTitleChangedPayload(itemID: itemID, contentID: itemID))
    }

    private func applyTitleFavorite(
        _ fields: [String: WebJSON],
        itemID: String,
        to model: TitleDetailModel,
        changes: inout TitleActionChanges
    ) async throws {
        let value = try Self.boolField(fields, "value")
        let previous = model.isFavorite
        await model.setFavorite(value)
        if model.isFavorite != previous {
            changes.favorite = (model.detail?.id ?? itemID, value)
        }
    }

    private func applyTitleWatchlist(
        _ fields: [String: WebJSON],
        itemID: String,
        to model: TitleDetailModel,
        changes: inout TitleActionChanges
    ) async throws {
        // The title page's own watchlist toggle: acts on this page's
        // title (a film, a series or an individual episode), never on a
        // parent series or season chosen by the view.
        let value = try Self.boolField(fields, "value")
        let previous = model.isInWatchlist
        await model.setWatchlist(value)
        if model.isInWatchlist != previous {
            changes.watchlist = (model.detail?.id ?? itemID, value)
        }
    }

    private func applyEpisodeFavorite(
        _ fields: [String: WebJSON],
        changes: inout TitleActionChanges,
        to model: TitleDetailModel
    ) async throws {
        let episodeID = try Self.stringField(fields, "episodeID")
        let value = try Self.boolField(fields, "value")
        let previous = model.episodeFavorites[episodeID] ?? false
        await model.setEpisodeFavorite(episodeID, favorite: value)
        if (model.episodeFavorites[episodeID] ?? false) != previous {
            changes.favorite = (episodeID, value)
        }
    }

    private func applyEpisodeWatchlist(
        _ fields: [String: WebJSON],
        changes: inout TitleActionChanges,
        to model: TitleDetailModel
    ) async throws {
        let episodeID = try Self.stringField(fields, "episodeID")
        let value = try Self.boolField(fields, "value")
        let previous = model.episodeWatchlist[episodeID] ?? false
        await model.setEpisodeWatchlist(episodeID, inWatchlist: value)
        if (model.episodeWatchlist[episodeID] ?? false) != previous {
            changes.watchlist = (episodeID, value)
        }
    }
}
