//
//  TitleRequestURL.swift
//  Astrid
//

import Foundation

/// A title page's paths, built from the documented patterns.
///
/// The identifiers are percent-encoded as single segments, so a catalog id such
/// as `movie:heat-1995` is sent exactly and a value containing a slash cannot
/// reach a different route.
nonisolated enum TitleRequestURL {
    /// `getCatalogItem`: `/api/v2/catalog/items/{id}`.
    static func item(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/catalog/items/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `listSeriesSeasons`: `/api/v2/catalog/series/{id}/seasons`.
    static func seasons(seriesID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/catalog/series/\(escaped(seriesID))/seasons", baseURL: baseURL)
    }

    /// `getSeriesSeason`: `/api/v2/catalog/series/{id}/seasons/{num}`.
    static func season(seriesID: String, number: Int, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/catalog/series/\(escaped(seriesID))/seasons/\(number)", baseURL: baseURL)
    }

    /// `listSeasonEpisodes`: `/api/v2/catalog/series/{id}/seasons/{num}/episodes`.
    static func episodes(seriesID: String, season: Int, baseURL: URL) -> URL {
        self.season(seriesID: seriesID, number: season, baseURL: baseURL)
            .appendingPathComponent("episodes")
    }

    /// `createThemeSongPlayback`: `/api/v2/catalog/items/{id}/themes/{theme_id}/playback`.
    static func themePlayback(ownerID: String, themeID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/catalog/items/\(escaped(ownerID))/themes/\(escaped(themeID))/playback",
            baseURL: baseURL
        )
    }

    /// `markWatched` / `unmarkWatched`: `/api/v2/watched/{id}`.
    static func watched(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/watched/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `getWatchState`: `/api/v2/watch/{id}`, the playback entry point. It names
    /// every playable file, which is where a playback start's `file_id` comes
    /// from. Note the different path from `watched(_:)`, which marks an item.
    static func watch(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/watch/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `addFavorite` / `deleteFavorite`: `/api/v2/favorites/{item_id}`.
    static func favorite(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/favorites/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `setRating` / `deleteRating`: `/api/v2/ratings/{item_id}`.
    static func rating(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/ratings/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `markNotInterested` / `unmarkNotInterested`: `/api/v2/not-interested/{item_id}`.
    static func notInterested(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/not-interested/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `addWatchlistItem` / `removeWatchlistItem`: `/api/v2/watchlist/{item_id}`.
    static func watchlist(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/watchlist/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `getFavoriteMembership`: `/api/v2/favorites/{item_id}/membership`.
    static func favoriteMembership(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/favorites/\(escaped(itemID))/membership", baseURL: baseURL)
    }

    /// `getWatchlistMembership`: `/api/v2/watchlist/{item_id}/membership`.
    static func watchlistMembership(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/watchlist/\(escaped(itemID))/membership", baseURL: baseURL)
    }

    /// `listSimilar`: `/api/v2/recommendations/similar/{item_id}`.
    static func similar(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/recommendations/similar/\(escaped(itemID))", baseURL: baseURL)
    }

    /// `listProgress`: `/api/v2/progress`, newest change first. The caller adds
    /// the `status`, `limit` and `cursor` query items.
    static func progress(baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/progress", baseURL: baseURL)
    }

    // MARK: - Metadata curation (`/api/v2/admin/items/{id}/…`)

    /// `updateAdminItemMetadata`: `PATCH /api/v2/admin/items/{id}/metadata`.
    static func metadataAdminEdit(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/metadata", baseURL: baseURL)
    }

    /// `refreshAdminItemMetadata`: `POST /api/v2/admin/items/{id}/refresh-metadata`.
    static func metadataAdminRefresh(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/refresh-metadata", baseURL: baseURL)
    }

    /// `getAdminJob`: `GET /api/v2/admin/jobs/{id}`, the retained job resource
    /// an accepted item metadata refresh points at (`Location`).
    static func adminJob(jobID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/jobs/\(escaped(jobID))", baseURL: baseURL)
    }

    /// `searchAdminItemMatches`: `POST /api/v2/admin/items/{id}/match/search`.
    static func metadataAdminMatchSearch(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/match/search", baseURL: baseURL)
    }

    /// `applyAdminItemMatch`: `POST /api/v2/admin/items/{id}/match/apply`.
    static func metadataAdminMatchApply(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/match/apply", baseURL: baseURL)
    }

    /// `getAdminItemMatchHints`: `GET /api/v2/admin/items/{id}/match/hints`.
    static func metadataAdminMatchHints(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/match/hints", baseURL: baseURL)
    }

    /// `listAdminItemImages`: `GET /api/v2/admin/items/{id}/images`.
    static func metadataAdminImages(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/images", baseURL: baseURL)
    }

    /// `applyAdminItemImage`: `POST /api/v2/admin/items/{id}/images/apply`.
    static func metadataAdminImagesApply(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/images/apply", baseURL: baseURL)
    }

    /// `uploadAdminItemImage`: `POST /api/v2/admin/items/{id}/images/upload`.
    static func metadataAdminImagesUpload(itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/admin/items/\(escaped(itemID))/images/upload", baseURL: baseURL)
    }

    /// An identifier made safe as one path segment (RFC 3986 `pchar`).
    static func escaped(_ identifier: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
        return identifier.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
