//
//  WebSessionController+Favorites.swift
//  Astrid
//
//  The favourites synchronisation helpers: a confirmed favourites write drops
//  the cached favourites grid (so the next read lists the profile's current
//  favourites) and propagates the confirmed flag to every other cached title
//  page of the same item, mirroring the watchlist helpers in
//  `WebSessionController+Browsing.swift`.
//

import Foundation

extension WebSessionController {

    /// A favourites write for the acting profile was confirmed by the server:
    /// drop the cached favourites grid so the next read lists the profile's
    /// current favourites (a removed item is gone, an added one appears).
    func favoritesDidChange() {
        browseModels["favorites"] = nil
    }

    /// A favourites write answered the server for one item. Every other cached
    /// title page of that item takes the confirmed flag on now — an episode's
    /// own page and the series page listing it stay in step whichever one
    /// toggled it.
    func propagateConfirmedFavorite(
        itemID: String,
        isFavorite: Bool,
        excluding origin: TitleDetailModel? = nil
    ) {
        for (_, cached) in titleModels where cached !== origin {
            if cached.detail?.id == itemID || cached.listsEpisode(itemID) {
                cached.applyConfirmedFavorite(isFavorite, itemID: itemID)
            }
        }
    }
}
