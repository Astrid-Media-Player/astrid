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
        var toast: TitleDetailModel.Toast?
        var includesToast = false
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
        let watchedItemID = try await applyTitleActionBody(
            type, fields: fields, itemID: itemID, to: model, changes: &changes)
        if let watchedItemID, titleModels[itemID] === model {
            watchedDidChange(itemID: watchedItemID, excluding: model)
        }
        return changes
    }

    private func applyTitleActionBody(
        _ type: String,
        fields: [String: WebJSON],
        itemID: String,
        to model: TitleDetailModel,
        changes: inout TitleActionChanges
    ) async throws -> String? {
        var watchedItemID: String?
        switch type {
        case "watched":
            watchedItemID = try await applyTitleWatched(fields, itemID: itemID, to: model)
        case "favorite":
            try await applyTitleFavorite(fields, itemID: itemID, to: model, changes: &changes)
        case "watchlist":
            try await applyTitleWatchlist(fields, itemID: itemID, to: model, changes: &changes)
        case "episodeWatched":
            watchedItemID = try await applyEpisodeWatched(
                fields, to: model, changes: &changes)
        case "episodeFavorite":
            try await applyEpisodeFavorite(fields, changes: &changes, to: model)
        case "episodeWatchlist":
            try await applyEpisodeWatchlist(fields, changes: &changes, to: model)
        case "seasonWatched":
            watchedItemID = try await applySeasonWatched(fields, to: model)
        default:
            watchedItemID = try await applyPersonalAction(
                type, fields: fields, itemID: itemID, to: model, changes: &changes)
        }
        return watchedItemID
    }

    /// What the action was for, as its toast names it.
    static func titleActionAttempt(
        _ type: String, fields: [String: WebJSON], in model: TitleDetailModel
    ) -> TitleActionAttempt? {
        let value = fields["value"]?.boolValue() ?? false
        let action: TitleActionAttempt.Action
        switch type {
        case "watched", "episodeWatched", "seasonWatched": action = .watched(value)
        case "favorite", "episodeFavorite": action = .favorite(value)
        case "watchlist", "episodeWatchlist": action = .watchlist(value)
        case "rating": action = .rating(removing: fields["value", default: .null] == .null)
        case "notInterested": action = .notInterested(value)
        default: return nil
        }
        let subject: String? = if let episodeID = fields["episodeID"]?.stringValue {
            model.episodeName(episodeID)
        } else if let seasonID = fields["seasonID"]?.stringValue {
            model.seasonName(seasonID)
        } else {
            nil
        }
        guard let subject = subject ?? model.detail?.toastName else { return nil }
        return TitleActionAttempt(action: action, subject: subject)
    }

    /// The action already updated its own page. Ask Home for Silo's new
    /// Continue Watching and Next Up rows, even while Home is off screen.
    func watchedDidChange(itemID: String, excluding updatedTitle: TitleDetailModel? = nil) {
        invalidatePlaybackSurface(excluding: updatedTitle)
        emitEvent(WebBridgeEvents.titleChanged, WebTitleChangedPayload(itemID: itemID, contentID: itemID))
    }

    private func applyTitleWatched(
        _ fields: [String: WebJSON],
        itemID: String,
        to model: TitleDetailModel
    ) async throws -> String? {
        let value = try Self.boolField(fields, "value")
        return await model.setWatched(value) ? itemID : nil
    }

    private func applyEpisodeWatched(
        _ fields: [String: WebJSON],
        to model: TitleDetailModel,
        changes: inout TitleActionChanges
    ) async throws -> String? {
        let episodeID = try Self.stringField(fields, "episodeID")
        let value = try Self.boolField(fields, "value")
        let result = await model.performEpisodeWatched(episodeID, watched: value)
        changes.toast = result.toast
        changes.includesToast = true
        return result.changed ? episodeID : nil
    }

    private func applySeasonWatched(
        _ fields: [String: WebJSON],
        to model: TitleDetailModel
    ) async throws -> String? {
        let seasonID = try Self.stringField(fields, "seasonID")
        let value = try Self.boolField(fields, "value")
        return await model.setSeasonWatched(seasonID, watched: value) ? seasonID : nil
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

private extension TitleDetailModel {
    func episodeName(_ episodeID: String) -> String? {
        episodesBySeason.values.lazy.flatMap { $0 }.first { $0.id == episodeID }
            .map { Self.joined([$0.numbering, $0.title]) }
    }

    func seasonName(_ seasonID: String) -> String? {
        seasons.first { $0.id == seasonID }.map { Self.joined([detail?.title ?? "", $0.label]) }
    }

    static func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension TitleDetail {
    /// The name a toast uses: an episode with its number, as its card says it,
    /// and a season with its show.
    var toastName: String {
        if isEpisode, let seasonNumber, let episodeNumber {
            return "S\(seasonNumber) E\(episodeNumber) · \(title)"
        }
        return kind == "season" && !seriesTitle.isEmpty ? "\(seriesTitle) · \(title)" : title
    }
}
