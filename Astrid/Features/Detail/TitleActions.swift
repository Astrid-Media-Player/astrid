//
//  TitleActions.swift
//  Astrid
//

import Foundation

/// What the server answers to an action that changes nothing but state: 204,
/// no body.
nonisolated struct NoContent: Sendable {}

/// The writes a title page makes: marking watched, favouriting.
///
/// Each is a documented operation that answers 204, so success has nothing to
/// decode. They are deliberately separate calls rather than one "update item":
/// the contract has no such thing, and inventing a batch would let one part
/// succeed while another silently did not.
nonisolated protocol TitleActing: Sendable {
    /// `markWatched` / `unmarkWatched`.
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws
    /// `addFavorite` / `deleteFavorite`.
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws
    /// `addWatchlistItem` / `removeWatchlistItem`: one item's own content id,
    /// never a parent series or season.
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws
}

nonisolated extension TitleActing {
    /// Test doubles that predate the watchlist write need not implement it:
    /// the production client (`HomeClient`) does, and a page whose client
    /// accepts the write in silence is the same "the write landed" shape the
    /// existing stubs use for watched and favourite.
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

/// The personal-list membership and watchlist write an episode row needs.
///
/// `getFavoriteMembership` / `getWatchlistMembership` answer whether one item
/// is on the profile's list (`is_member`), and `addWatchlistItem` /
/// `removeWatchlistItem` put an episode on the watchlist or take it off. The
/// episode listing itself (`listSeasonEpisodes`) carries no favourite or
/// watchlist flags — `user_data` is the watch rollup only — so an episode
/// row reads membership per episode, as Silo's own Apple client does.
nonisolated protocol EpisodePersonalListActing: Sendable {
    /// `getFavoriteMembership` / `getWatchlistMembership`: whether the item is
    /// on that list for the acting profile.
    func personalListMembership(
        favorites: Bool, itemID: String, _ scope: ProfileScope
    ) async throws -> Bool
    /// `addWatchlistItem` / `removeWatchlistItem` for one item.
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws
}

/// `PersonalListMembership`: `{item_id, is_member, added_at?}`.
nonisolated struct PersonalListMembership: Decodable, Equatable, Sendable {
    let isMember: Bool

    private enum CodingKeys: String, CodingKey {
        case isMember = "is_member"
    }
}

/// The single write a season listing makes: marking one episode watched or
/// unwatched. It is the same documented operation (`markWatched` /
/// `unmarkWatched`, `POST` / `DELETE /api/v2/watched/{id}`) a title page uses,
/// narrowed to what an episode row needs so it can be driven on its own.
nonisolated protocol WatchedWriting: Sendable {
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws
}

extension HomeClient: TitleActing, WatchedWriting, EpisodePersonalListActing {
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: TitleRequestURL.watched(itemID: itemID, baseURL: scope.baseURL))
        request.httpMethod = watched ? "POST" : "DELETE"
        try await sendWithoutResponse(request, scope: scope)
    }

    // `setWatchlist(_:itemID:_:)` already exists on this type from its
    // `HomeReading` conformance (`HomeClient.swift`): the same documented
    // `addWatchlistItem` / `removeWatchlistItem` write satisfies `TitleActing`
    // and `EpisodePersonalListActing` alike, so the Home cards, the title
    // page's own watchlist button and the season rows all use one operation.

    func personalListMembership(
        favorites: Bool, itemID: String, _ scope: ProfileScope
    ) async throws -> Bool {
        let url = favorites
            ? TitleRequestURL.favoriteMembership(itemID: itemID, baseURL: scope.baseURL)
            : TitleRequestURL.watchlistMembership(itemID: itemID, baseURL: scope.baseURL)
        return try await get(url, scope: scope, decoding: PersonalListMembership.self).isMember
    }

    func similar(
        itemID: String,
        _ scope: ProfileScope,
        limit: Int,
        posterWidth: Int?
    ) async throws -> [CatalogCard] {
        var components = URLComponents(
            url: TitleRequestURL.similar(itemID: itemID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let posterWidth { query.append(URLQueryItem(name: "poster_width", value: String(posterWidth))) }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let collection = try await get(url, scope: scope, decoding: SimilarCollection.self)
        return collection.items
    }
}

/// The `listSimilar` envelope: a catalog collection, which carries a page the
/// row does not ask for.
nonisolated struct SimilarCollection: Decodable, Sendable {
    let items: [CatalogCard]

    private enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([CatalogCard].self, forKey: .items) ?? []
    }
}
