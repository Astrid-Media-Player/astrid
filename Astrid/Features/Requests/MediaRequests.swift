//
//  MediaRequests.swift
//  Astrid
//
//  Asking for titles the server does not have, and the inbox that says what
//  became of them.
//

import Foundation

nonisolated struct RequestMediaState: Decodable, Equatable, Sendable {
    let requestable: Bool
    let requestedByViewer: Bool
    private enum CodingKeys: String, CodingKey { case requestable, requestedByViewer = "requested_by_viewer" }
}

/// `RequestMediaResult`: a title found outside the library.
nonisolated struct RequestableTitle: Decodable, Equatable, Sendable {
    let mediaType: String
    let tmdbID: Int
    let title: String
    let year: Int?
    let overview: String?
    let libraryContentID: String?
    let request: RequestMediaState

    private enum CodingKeys: String, CodingKey {
        case title, year, overview, request
        case mediaType = "media_type"
        case tmdbID = "tmdb_id"
        case libraryContentID = "library_content_id"
    }
}

/// `MediaRequest`: one of the viewer's own requests.
nonisolated struct MediaRequest: Decodable, Equatable, Sendable {
    let id: String
    let title: String
    let year: Int?
    /// The one state to show, from `pending` to `available` or `declined`.
    let state: String
    let outcomeReason: String?
    let libraryContentID: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, year, state
        case outcomeReason = "outcome_reason"
        case libraryContentID = "library_content_id"
    }
}

/// `NotificationItem`.
nonisolated struct InboxItem: Decodable, Equatable, Sendable {
    let id: String
    let type: String
    let createdAt: String
    let readAt: String?
    let seriesTitle: String?
    let episodeTitle: String?
    let episodeID: String?
    let seriesID: String?
    let seasonNumber: Int?
    let episodeNumber: Int?

    private enum CodingKeys: String, CodingKey {
        case id, type
        case createdAt = "created_at"
        case readAt = "read_at"
        case seriesTitle = "series_title"
        case episodeTitle = "episode_title"
        case episodeID = "episode_id"
        case seriesID = "series_id"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
    }
}

nonisolated struct Inbox: Decodable, Equatable, Sendable {
    let items: [InboxItem]
    /// Marks everything in this answer read, and nothing that came later.
    let readCutoff: String
    private enum CodingKeys: String, CodingKey { case items, readCutoff = "read_cutoff" }
}

/// `CatalogBoxSetDetail`: the films of one series the library holds.
nonisolated struct TitleBoxSet: Decodable, Sendable {
    let title: String
    let items: [CatalogCard]
}

private nonisolated struct Items<Item: Decodable & Sendable>: Decodable, Sendable {
    let items: [Item]
}

private nonisolated struct RequestResults: Decodable, Sendable { let results: [RequestableTitle] }
private nonisolated struct ItemBoxSet: Decodable, Sendable {
    let boxSet: TitleBoxSet?
    private enum CodingKeys: String, CodingKey { case boxSet = "box_set" }
}

/// `createRequest`.
private nonisolated struct RequestBody: Encodable, Sendable {
    let mediaType: String
    let tmdbID: Int
    let title: String
    let year: Int?

    private enum CodingKeys: String, CodingKey {
        case title, year
        case mediaType = "media_type"
        case tmdbID = "tmdb_id"
    }
}

extension HomeClient {
    /// `searchRequestMedia`.
    func searchRequests(_ query: String, _ scope: ProfileScope) async throws -> [RequestableTitle] {
        var url = SiloRequestURL.make(path: "/api/v2/requests/search", baseURL: scope.baseURL)
        url.append(queryItems: [URLQueryItem(name: "q", value: query)])
        return try await get(
            url, scope: scope, decoding: RequestResults.self, operationName: "searchRequestMedia").results
    }

    /// `listMyRequests`, newest first.
    func myRequests(_ scope: ProfileScope) async throws -> [MediaRequest] {
        let url = SiloRequestURL.make(path: "/api/v2/requests/mine", baseURL: scope.baseURL)
        return try await get(
            url, scope: scope, decoding: Items<MediaRequest>.self, operationName: "listMyRequests").items
    }

    /// `createRequest`: a whole film or series.
    func createRequest(
        mediaType: String, tmdbID: Int, title: String, year: Int?, _ scope: ProfileScope
    ) async throws {
        try await post(
            "/api/v2/requests", RequestBody(mediaType: mediaType, tmdbID: tmdbID, title: title, year: year),
            "createRequest", scope)
    }

    /// `cancelRequest`.
    func cancelRequest(id: String, _ scope: ProfileScope) async throws {
        try await post(
            "/api/v2/requests/\(ProfileRequestURL.escapedSegment(id))/cancel", [String: String](), "cancelRequest", scope)
    }

    /// `listNotifications`: the newest page.
    func inbox(_ scope: ProfileScope) async throws -> Inbox {
        let url = SiloRequestURL.make(path: "/api/v2/notifications", baseURL: scope.baseURL)
        return try await get(url, scope: scope, decoding: Inbox.self, operationName: "listNotifications")
    }

    /// `markNotificationsRead`.
    func markInboxRead(through cutoff: String, _ scope: ProfileScope) async throws {
        try await post("/api/v2/notifications/read-all", ["through": cutoff], "markNotificationsRead", scope)
    }

    /// `getCatalogItemBoxSet`. Older servers have no such route.
    func boxSet(itemID: String, _ scope: ProfileScope) async throws -> TitleBoxSet? {
        let url = SiloRequestURL.make(
            path: "/api/v2/catalog/items/\(ProfileRequestURL.escapedSegment(itemID))/box-set", baseURL: scope.baseURL)
        return try await get(url, scope: scope, decoding: ItemBoxSet.self, operationName: "getCatalogItemBoxSet").boxSet
    }

    private func post(
        _ path: String, _ body: some Encodable, _ operationName: String, _ scope: ProfileScope
    ) async throws {
        let url = SiloRequestURL.make(path: path, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "POST", url: url, context: .profile(scope), operationName: operationName)
        try await sendWithoutResponse(request, scope: scope, operationName: operationName)
    }
}
