//
//  TVClient.swift
//  Astrid
//
//  The TV reads and writes over the app's shared request rules.
//

import Foundation

/// Which of the profile's channels a list keeps. The filters combine.
nonisolated struct TVListFilter: Equatable, Sendable {
    var collectionID: String?
    var group: String?
    var favoritesOnly = false
    var programKind: String?
    var search: String?

    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let collectionID { items.append(URLQueryItem(name: "collection_id", value: collectionID)) }
        if let group { items.append(URLQueryItem(name: "group", value: group)) }
        if favoritesOnly { items.append(URLQueryItem(name: "favorites_only", value: "true")) }
        if let programKind { items.append(URLQueryItem(name: "program_kind", value: programKind)) }
        if let search { items.append(URLQueryItem(name: "q", value: search)) }
        return items
    }
}

nonisolated struct TVCapabilityAnswer: Sendable {
    /// Nil when the server answered `304 Not Modified`.
    let capability: TVCapability?
    let etag: String?
}

nonisolated protocol TVServing: Sendable {
    func tvCapability(etag: String?, _ scope: ProfileScope) async throws -> TVCapabilityAnswer
    func tvCollections(_ scope: ProfileScope) async throws -> TVCollections
    func tvGroups(_ scope: ProfileScope) async throws -> TVGroups
    func tvOnNow(_ query: [URLQueryItem], _ scope: ProfileScope) async throws -> TVOnNowPage
    func tvGuide(_ query: [URLQueryItem], _ scope: ProfileScope) async throws -> TVGuidePage
    /// The catalogue's summary of what a channel plays at an instant.
    func tvGuideSummary(channelID: String, at instant: Date, _ scope: ProfileScope) async throws -> TVProgramSummary?
    func tvProgram(_ id: String, _ scope: ProfileScope) async throws -> TVProgram
    /// The whole description of a catalogue title: a summary's is cut short.
    func tvTitleOverview(itemID: String, _ scope: ProfileScope) async throws -> String?
    func tuneTVChannel(_ id: String, _ scope: ProfileScope) async throws -> TVTune
    func setTVFavorite(_ favorite: Bool, channelID: String, _ scope: ProfileScope) async throws
    func setTVCollection(hidden: Bool, collectionID: String, _ scope: ProfileScope) async throws
    func tvHomeRows(editing: Bool, _ scope: ProfileScope) async throws -> (rows: TVHomeRows, etag: String?)
    func replaceTVHomeRows(_ rows: [WebJSON], etag: String, _ scope: ProfileScope) async throws
    func startTVLiveSession(channelID: String, _ start: TVLiveStart, _ scope: ProfileScope) async throws -> TVLiveSession
    func tvLiveSession(_ id: String, wait: Bool, _ scope: ProfileScope) async throws -> TVLiveSession
    func heartbeatTVLiveSession(_ id: String, _ beat: TVLiveHeartbeat, _ scope: ProfileScope) async throws -> TVLiveSession
    func stopTVLiveSession(_ id: String, release: Bool, _ scope: ProfileScope) async throws
}

nonisolated enum TVRequestURL {
    static func make(_ path: String, baseURL: URL, query: [URLQueryItem] = []) -> URL {
        let url = SiloRequestURL.make(path: "/api/v2/tv/\(path)", baseURL: baseURL)
        return query.isEmpty ? url : url.appending(queryItems: query)
    }

    static func segment(_ id: String) -> String { HomeRequestURL.escapedSegment(id) }
}

extension HomeClient: TVServing {
    func tvCapability(etag: String?, _ scope: ProfileScope) async throws -> TVCapabilityAnswer {
        var request = URLRequest(url: TVRequestURL.make("capabilities", baseURL: scope.baseURL))
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let response = try await respondAllowingNotModified(request, scope: scope, operationName: "getTVCapabilities")
        guard response.status != 304 else {
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
            return TVCapabilityAnswer(capability: nil, etag: response.etag ?? etag)
        }
        do {
            let capability = try JSONDecoder().decode(TVCapability.self, from: response.data)
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
            return TVCapabilityAnswer(capability: capability, etag: response.etag)
        } catch {
            response.exchange.completeDecodingFailure(
                status: response.status, body: response.data, error: error, contentType: response.contentType)
            throw SiloAPIError.decodingFailed(
                statusCode: response.status, detail: SiloDiagnosticExchange.describe(decodingError: error))
        }
    }

    func tvCollections(_ scope: ProfileScope) async throws -> TVCollections {
        try await get(
            TVRequestURL.make("collections", baseURL: scope.baseURL,
                              query: [URLQueryItem(name: "include_hidden", value: "true")]),
            scope: scope, decoding: TVCollections.self, operationName: "listTVCollections")
    }

    func tvGroups(_ scope: ProfileScope) async throws -> TVGroups {
        try await get(TVRequestURL.make("groups", baseURL: scope.baseURL),
                      scope: scope, decoding: TVGroups.self, operationName: "listTVGroups")
    }

    func tvOnNow(_ query: [URLQueryItem], _ scope: ProfileScope) async throws -> TVOnNowPage {
        try await get(TVRequestURL.make("on-now", baseURL: scope.baseURL, query: query),
                      scope: scope, decoding: TVOnNowPage.self, operationName: "getTVOnNow")
    }

    func tvGuide(_ query: [URLQueryItem], _ scope: ProfileScope) async throws -> TVGuidePage {
        try await get(TVRequestURL.make("guide", baseURL: scope.baseURL, query: query),
                      scope: scope, decoding: TVGuidePage.self, operationName: "getTVGuide")
    }

    func tvGuideSummary(
        channelID: String, at instant: Date, _ scope: ProfileScope
    ) async throws -> TVProgramSummary? {
        struct Page: Decodable { let summaries: [String: TVProgramSummary]? }
        let query = [
            URLQueryItem(name: "channel_id", value: channelID),
            URLQueryItem(name: "start", value: TVInstant.string(instant)),
            URLQueryItem(name: "end", value: TVInstant.string(instant.addingTimeInterval(1))),
            URLQueryItem(name: "include", value: "summary"),
            URLQueryItem(name: "backdrop_width", value: "1280")
        ]
        let page = try await get(
            TVRequestURL.make("guide", baseURL: scope.baseURL, query: query),
            scope: scope, decoding: Page.self, operationName: "getTVGuide")
        return page.summaries?.values.first
    }

    func tvProgram(_ id: String, _ scope: ProfileScope) async throws -> TVProgram {
        try await get(TVRequestURL.make("programs/\(TVRequestURL.segment(id))", baseURL: scope.baseURL),
                      scope: scope, decoding: TVProgram.self, operationName: "getTVProgram")
    }

    func tvTitleOverview(itemID: String, _ scope: ProfileScope) async throws -> String? {
        struct Title: Decodable { let overview: String? }
        return try await get(
            TitleRequestURL.item(itemID: itemID, baseURL: scope.baseURL),
            scope: scope, decoding: Title.self, operationName: "getCatalogItem").overview
    }

    func tuneTVChannel(_ id: String, _ scope: ProfileScope) async throws -> TVTune {
        var request = URLRequest(
            url: TVRequestURL.make("channels/\(TVRequestURL.segment(id))/tune", baseURL: scope.baseURL))
        request.httpMethod = "POST"
        return try await sendJSONRequest(request, scope: scope, decoding: TVTune.self, operationName: "tuneTVChannel")
    }

    func setTVFavorite(_ favorite: Bool, channelID: String, _ scope: ProfileScope) async throws {
        try await writeMark("favorites/\(TVRequestURL.segment(channelID))", set: favorite, scope,
                            operationName: favorite ? "addTVFavorite" : "removeTVFavorite")
    }

    func setTVCollection(hidden: Bool, collectionID: String, _ scope: ProfileScope) async throws {
        try await writeMark("hidden-collections/\(TVRequestURL.segment(collectionID))", set: hidden, scope,
                            operationName: hidden ? "hideTVCollection" : "showTVCollection")
    }

    private func writeMark(_ path: String, set: Bool, _ scope: ProfileScope, operationName: String) async throws {
        var request = URLRequest(url: TVRequestURL.make(path, baseURL: scope.baseURL))
        request.httpMethod = set ? "PUT" : "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: operationName)
    }

    func tvHomeRows(editing: Bool, _ scope: ProfileScope) async throws -> (rows: TVHomeRows, etag: String?) {
        let query = editing ? [URLQueryItem(name: "editing", value: "true")] : []
        let answer = try await sendRespondingWithETag(
            URLRequest(url: TVRequestURL.make("home-rows", baseURL: scope.baseURL, query: query)),
            scope: scope, decoding: TVHomeRows.self, operationName: "listTVHomeRows")
        return (answer.value, answer.etag)
    }

    func replaceTVHomeRows(_ rows: [WebJSON], etag: String, _ scope: ProfileScope) async throws {
        var request = try jsonRequest(
            "home-rows", method: "PUT", body: WebJSON.object(["items": .array(rows)]), scope,
            operationName: "replaceTVHomeRows")
        request.setValue(etag, forHTTPHeaderField: "If-Match")
        try await sendWithoutResponse(request, scope: scope, operationName: "replaceTVHomeRows")
    }

    func startTVLiveSession(
        channelID: String, _ start: TVLiveStart, _ scope: ProfileScope
    ) async throws -> TVLiveSession {
        var request = try jsonRequest(
            "channels/\(TVRequestURL.segment(channelID))/session", method: "POST", body: start, scope,
            operationName: "startTVLiveSession")
        // The server gives a channel 30 seconds to start.
        request.timeoutInterval = 35
        return try await sendKeepingRetryAfter(request, scope, operationName: "startTVLiveSession")
    }

    func tvLiveSession(_ id: String, wait: Bool, _ scope: ProfileScope) async throws -> TVLiveSession {
        let query = wait ? [URLQueryItem(name: "wait_seconds", value: "10")] : []
        var request = URLRequest(url: TVRequestURL.make(
            "sessions/\(TVRequestURL.segment(id))", baseURL: scope.baseURL, query: query))
        // Allow the full server wait plus transport overhead.
        request.timeoutInterval = wait ? 15 : 10
        return try await sendKeepingRetryAfter(request, scope, operationName: "getTVLiveSession")
    }

    func heartbeatTVLiveSession(
        _ id: String, _ beat: TVLiveHeartbeat, _ scope: ProfileScope
    ) async throws -> TVLiveSession {
        var request = try jsonRequest(
            "sessions/\(TVRequestURL.segment(id))/heartbeat", method: "POST", body: beat, scope,
            operationName: "heartbeatTVLiveSession")
        // One that never answers must not be the last.
        request.timeoutInterval = 10
        return try await sendKeepingRetryAfter(request, scope, operationName: "heartbeatTVLiveSession")
    }

    func stopTVLiveSession(_ id: String, release: Bool, _ scope: ProfileScope) async throws {
        let query = release ? [URLQueryItem(name: "release", value: "true")] : []
        var request = URLRequest(url: TVRequestURL.make(
            "sessions/\(TVRequestURL.segment(id))", baseURL: scope.baseURL, query: query))
        request.httpMethod = "DELETE"
        do {
            try await sendWithoutResponse(request, scope: scope, operationName: "stopTVLiveSession")
        } catch SiloAPIError.problem(let problem) where release && problem.status == 422 {
            try await stopTVLiveSession(id, release: false, scope)
        }
    }

    private func jsonRequest(
        _ path: String, method: String, body: some Encodable, _ scope: ProfileScope, operationName: String
    ) throws -> URLRequest {
        let url = TVRequestURL.make(path, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: method, url: url, context: .profile(scope), operationName: operationName)
        return request
    }

    /// Live refusals carry their wait in `Retry-After`, which the shared
    /// problem error does not keep.
    private func sendKeepingRetryAfter(
        _ request: URLRequest, _ scope: ProfileScope, operationName: String
    ) async throws -> TVLiveSession {
        var retryAfter: String?
        do {
            return try await sendJSONRequest(
                request, scope: scope, decoding: TVLiveSession.self, operationName: operationName,
                mapHTTPFailure: { _, raw in
                    retryAfter = raw
                    return nil
                })
        } catch SiloAPIError.problem(let problem) {
            throw TVRequestRefusal(problem: problem, retryAfterSeconds: retryAfter.flatMap(Double.init))
        }
    }
}
