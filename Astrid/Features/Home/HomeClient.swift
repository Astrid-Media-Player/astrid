//
//  HomeClient.swift
//  Astrid
//

import Foundation

/// Bearer session plus the profile acting, which every Home read requires.
///
/// `GET /home/layout` marks `X-Profile-Id` required and `X-Profile-Token`
/// optional, the token being the proof for a PIN-locked profile. Sending both
/// is what makes the server answer for the profile the person chose.
nonisolated struct ProfileScope: Sendable, Equatable {
    let baseURL: URL
    let accessToken: String
    let profileID: String
    /// Present only for a profile that needed its PIN entered.
    let profileToken: String?
}

extension ProfileScope {
    /// Whether two scopes address the same server profile. Access and profile
    /// tokens rotate during a session, so credentials are not part of the
    /// profile's identity.
    func addressesSameProfile(as other: ProfileScope) -> Bool {
        baseURL == other.baseURL && profileID == other.profileID
    }
}

/// A decoded response body with the headers a write's caller reads beside it:
/// the strong validator (`ETag`), an accepted job's `Location` and its
/// `Retry-After`.
nonisolated struct HomeJSONResponse<Value: Decodable>: Sendable {
    let value: Value
    let etag: String?
    let location: String?
    let retryAfter: Int?
}

/// The Home reads Astrid makes, all with an explicit profile.
nonisolated protocol HomeReading: Sendable {
    /// The page's rows in display order, with the first few rows' cards.
    func layout(_ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?) async throws -> HomeLayout
    /// One row's cards, for a row the layout returned without them.
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection
    /// The libraries the acting profile may open, for the sidebar.
    func libraries(_ scope: ProfileScope) async throws -> [Library]
    /// Hides a card from a home surface (Continue Watching or Next Up) for the
    /// acting profile, with the documented `HomeDismissal` body.
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws
    /// `addFavorite` / `deleteFavorite`.
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws
    /// `addWatchlistItem` / `removeWatchlistItem`.
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws
}

/// The documented `HomeDismissal` body: the card's progress timestamp for
/// `continue_watching`, the series id for `next_up`. Absent fields are omitted
/// rather than sent as `null`: the schema types them as plain strings and
/// refuses a null.
nonisolated struct HomeDismissal: Encodable, Equatable, Sendable {
    let progressUpdatedAt: String?
    let seriesID: String?

    private enum CodingKeys: String, CodingKey {
        case progressUpdatedAt = "progress_updated_at"
        case seriesID = "series_id"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let progressUpdatedAt {
            try container.encode(progressUpdatedAt, forKey: .progressUpdatedAt)
        }
        if let seriesID {
            try container.encode(seriesID, forKey: .seriesID)
        }
    }
}

/// Home reads over the same rules as the rest of the app.
final class HomeClient: HomeReading, @unchecked Sendable {
    /// One pool for the clients that use the usual timeout. Every page model has
    /// a client of its own, and with a session each, every page opened new
    /// connections and, over HTTPS, repeated the TLS handshake. Each request
    /// carries its own account and profile, so the pool keeps no cookies and no
    /// responses that could outlive them.
    private static let sharedSession: URLSession = {
        let configuration = HomeClient.configuration(timeoutSeconds: defaultTimeoutSeconds)
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        // Over HTTP/1.1 a slow read holds its connection. Leave room for the
        // page on screen beside background reads.
        configuration.httpMaximumConnectionsPerHost = 12
        return URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
    }()

    static let defaultTimeoutSeconds: TimeInterval = 30

    private let session: URLSession
    private let ownsSession: Bool
    /// Shared with the feature extensions that encode their own JSON bodies
    /// (collections, settings, metadata) so every request is recorded the same.
    let diagnostics: SiloDiagnostics

    /// The app's client. The session is injectable so a test can watch a
    /// request at the wire rather than only the helper that fills it in.
    init(
        timeoutSeconds: TimeInterval = HomeClient.defaultTimeoutSeconds,
        session: URLSession? = nil, diagnostics: SiloDiagnostics = .shared
    ) {
        self.diagnostics = diagnostics
        if let session {
            self.session = session
            ownsSession = true
        } else if timeoutSeconds == Self.defaultTimeoutSeconds {
            self.session = Self.sharedSession
            ownsSession = false
        } else {
            self.session = URLSession(
                configuration: Self.configuration(timeoutSeconds: timeoutSeconds),
                delegate: RedirectRefusal(), delegateQueue: nil)
            ownsSession = true
        }
    }

    private static func configuration(timeoutSeconds: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds * 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        return configuration
    }

    deinit {
        if ownsSession { session.finishTasksAndInvalidate() }
    }

    /// `include_items` is capped at 4 by the contract; the caller passes what
    /// `getHomeCapabilities` reported.
    func layout(
        _ scope: ProfileScope,
        includeCards: Int,
        itemLimit: Int,
        posterWidth: Int?
    ) async throws -> HomeLayout {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .homeLayout, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [
            URLQueryItem(name: "include_items", value: String(max(0, min(includeCards, 4)))),
            URLQueryItem(name: "item_limit", value: String(itemLimit))
        ]
        if let posterWidth {
            // The width the app draws a poster at, in device pixels, so the
            // server returns the narrowest cached size that covers it.
            query.append(URLQueryItem(name: "poster_width", value: String(posterWidth)))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let layout = try await get(url, scope: scope, decoding: HomeLayout.self, operationName: "getHomeLayout")
        var sections: [HomeSection] = []
        for row in layout.includedSections {
            let cards = await namingEpisodeGroups(in: row.items, scope: scope, libraryID: row.libraryID)
            sections.append(row.withItems(cards))
        }
        return HomeLayout(sections: layout.sections, includedSections: sections)
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        var components = URLComponents(
            url: HomeRequestURL.sectionItems(sectionID: sectionID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        if let itemLimit {
            components?.queryItems = [URLQueryItem(name: "item_limit", value: String(itemLimit))]
        }
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let row = try await get(url, scope: scope, decoding: HomeSection.self, operationName: "getHomeSectionItems")
        let cards = await namingEpisodeGroups(in: row.items, scope: scope, libraryID: row.libraryID)
        return row.withItems(cards)
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] {
        let list = try await get(
            SiloRequestURL.make(entryPoint: .userLibraries, baseURL: scope.baseURL),
            scope: scope,
            decoding: LibraryList.self,
            operationName: "listUserLibraries"
        )
        return list.items
    }

    /// `PUT /api/v2/home/dismissals/{surface}/{item_id}`: answers 204.
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {
        let url = HomeRequestURL.dismissals(surface: surface, itemID: itemID, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try diagnostics.encodeBody(
            body,
            method: "PUT", url: url,
            context: .profile(scope),
            operationName: "dismissHomeItem"
        )
        try await sendWithoutResponse(request, scope: scope, operationName: "dismissHomeItem")
    }

    /// `PUT /api/v2/favorites/{item_id}` to add, `DELETE` to remove.
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: TitleRequestURL.favorite(itemID: itemID, baseURL: scope.baseURL))
        request.httpMethod = favorite ? "PUT" : "DELETE"
        try await sendWithoutResponse(
            request, scope: scope, operationName: favorite ? "addFavorite" : "deleteFavorite"
        )
    }

    /// `PUT /api/v2/watchlist/{item_id}` to add, `DELETE` to remove.
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: TitleRequestURL.watchlist(itemID: itemID, baseURL: scope.baseURL))
        request.httpMethod = inWatchlist ? "PUT" : "DELETE"
        try await sendWithoutResponse(
            request, scope: scope, operationName: inWatchlist ? "addWatchlistItem" : "removeWatchlistItem"
        )
    }

    /// A profile-scoped GET. Internal so the library reads, which live in
    /// their own file, use the same request rules instead of repeating them.
    func get<Value: Decodable>(
        _ url: URL, scope: ProfileScope, decoding: Value.Type, operationName: String? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> Value {
        var request = profileRequest(url, scope: scope)
        request.httpMethod = "GET"
        if let timeout { request.timeoutInterval = timeout }
        return try await send(request, decoding: Value.self, scope: scope, operationName: operationName)
    }

    /// A profile-scoped read whose body the caller parses itself.
    ///
    /// `get` decodes a `Decodable`, which suits the typed reads. A read that
    /// keeps only a few members of a large, additive document reads the raw body
    /// instead, so a field it does not know cannot fail its decoding.
    func rawGet(
        _ url: URL, scope: ProfileScope, operationName: String? = nil, maximumBytes: Int = ResponseLimit.document
    ) async throws -> Data {
        var request = profileRequest(url, scope: scope)
        request.httpMethod = "GET"
        let response = try await perform(
            request, scope: scope, operationName: operationName, decodesBody: false, maximumBytes: maximumBytes
        )
        return response.data
    }

    /// A profile-scoped write that answers 204: the request is made, the empty
    /// body is not decoded, and only a failure to perform it is thrown.
    func sendWithoutResponse(_ request: URLRequest, scope: ProfileScope, operationName: String? = nil) async throws {
        var request = request
        applyProfileHeaders(&request, scope: scope)
        _ = try await perform(request, scope: scope, operationName: operationName, decodesBody: false)
    }

    /// A profile-scoped write (POST/PATCH/PUT) whose response body is decoded.
    /// The caller sets the method, content type and body; the session headers
    /// and profile headers are applied here, over the app's request rules.
    func sendJSONRequest<Value: Decodable>(
        _ request: URLRequest, scope: ProfileScope, decoding: Value.Type, operationName: String? = nil,
        mapHTTPFailure: ((Int, String?) -> (any Error)?)? = nil
    ) async throws -> Value {
        var request = request
        applyProfileHeaders(&request, scope: scope)
        return try await respondKeepingHeaders(
            request, decoding: Value.self, scope: scope, operationName: operationName,
            mapHTTPFailure: mapHTTPFailure).value
    }

    /// A request carrying the client's headers and the profile's.
    private func profileRequest(_ url: URL, scope: ProfileScope) -> URLRequest {
        var request = URLRequest(url: url)
        applyProfileHeaders(&request, scope: scope)
        return request
    }

    /// The headers every authenticated request carries.
    private func applyProfileHeaders(_ request: inout URLRequest, scope: ProfileScope) {
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(scope.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(scope.profileID, forHTTPHeaderField: "X-Profile-Id")
        if let token = scope.profileToken {
            request.setValue(token, forHTTPHeaderField: "X-Profile-Token")
        }
        SiloClientIdentity.apply(to: &request)
        request.setValue(SiloClientIdentity.family, forHTTPHeaderField: "X-Silo-Client-Family")
        // The stable per-installation device: effective settings reads resolve
        // `profile_device` overrides against it (and register the device), and
        // device-scoped setting writes need it.
        request.setValue(PlaybackDeviceIdentity.id, forHTTPHeaderField: "X-Silo-Device-Id")
        request.setValue(PlaybackDeviceIdentity.name, forHTTPHeaderField: "X-Silo-Device-Name")
        request.setValue(PlaybackDeviceIdentity.platform, forHTTPHeaderField: "X-Silo-Device-Platform")
    }

    /// Performs a request and returns its raw response with diagnostics.
    ///
    /// Every exchange is recorded by `SiloDiagnostics`: method, endpoint,
    /// query and JSON body, server and profile context, status, response body,
    /// duration and the failure class. A 2xx is left open for the caller to
    /// complete with the decoding outcome when a body is expected;
    /// `decodesBody == false` marks a no-content operation complete at once.
    private func perform(
        _ request: URLRequest,
        scope: ProfileScope,
        operationName: String?,
        decodesBody: Bool,
        maximumBytes: Int = ResponseLimit.document,
        mapHTTPFailure: ((Int, String?) -> (any Error)?)? = nil
    ) async throws -> SiloDiagnosticHTTPResponse {
        let response = try await diagnostics.send(
            request, session: session, context: .profile(scope), operationName: operationName,
            maximumBytes: maximumBytes
        )
        guard (200..<300).contains(response.status) else {
            if let failure = mapHTTPFailure?(response.status, response.retryAfterRaw) {
                diagnostics.completeHTTPFailure(response)
                throw failure
            }
            throw diagnostics.httpFailureError(for: response)
        }
        if !decodesBody {
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
        }
        return response
    }

    /// Decodes one of the reads. A body that does not match the expected shape
    /// is reported as a decoding failure (`SiloAPIError.decodingFailed`) with
    /// the HTTP status preserved — never disguised as an HTTP error.
    func send<Value: Decodable>(
        _ request: URLRequest, decoding: Value.Type, scope: ProfileScope, operationName: String? = nil
    ) async throws -> Value {
        try await respond(request, decoding: Value.self, scope: scope, operationName: operationName).value
    }

    /// Decodes a response and keeps the strong validator (`ETag`) beside it.
    /// Collection edits are guarded by `If-Match`, so the editor needs both
    /// the representation and its tag from the same exchange.
    func respond<Value: Decodable>(
        _ request: URLRequest, decoding: Value.Type, scope: ProfileScope, operationName: String? = nil
    ) async throws -> (value: Value, etag: String?) {
        let response = try await respondKeepingHeaders(
            request, decoding: decoding, scope: scope, operationName: operationName
        )
        return (response.value, response.etag)
    }

    /// Decodes a response and keeps the response headers the caller reads
    /// beside it: the strong validator (`ETag`), the `Location` of an accepted
    /// job and its `Retry-After`.
    func respondKeepingHeaders<Value: Decodable>(
        _ request: URLRequest, decoding: Value.Type, scope: ProfileScope, operationName: String? = nil,
        mapHTTPFailure: ((Int, String?) -> (any Error)?)? = nil
    ) async throws -> HomeJSONResponse<Value> {
        let response = try await perform(
            request, scope: scope, operationName: operationName, decodesBody: true, mapHTTPFailure: mapHTTPFailure)
        do {
            let value = try JSONDecoder().decode(Value.self, from: response.data)
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
            return HomeJSONResponse(
                value: value, etag: response.etag, location: response.location, retryAfter: response.retryAfter
            )
        } catch {
            response.exchange.completeDecodingFailure(
                status: response.status, body: response.data, error: error, contentType: response.contentType
            )
            throw SiloAPIError.decodingFailed(
                statusCode: response.status,
                detail: SiloDiagnosticExchange.describe(decodingError: error)
            )
        }
    }

    /// Sends a profile-scoped write whose response body is decoded and whose
    /// `ETag` is kept.
    func sendRespondingWithETag<Value: Decodable>(
        _ request: URLRequest, scope: ProfileScope, decoding: Value.Type, operationName: String? = nil
    ) async throws -> (value: Value, etag: String?) {
        let response = try await sendRespondingKeepingHeaders(
            request, scope: scope, decoding: decoding, operationName: operationName
        )
        return (response.value, response.etag)
    }

    /// Sends a profile-scoped write whose response body is decoded and whose
    /// `ETag`, `Location` and `Retry-After` headers are kept.
    func sendRespondingKeepingHeaders<Value: Decodable>(
        _ request: URLRequest, scope: ProfileScope, decoding: Value.Type, operationName: String? = nil
    ) async throws -> HomeJSONResponse<Value> {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyProfileHeaders(&request, scope: scope)
        return try await respondKeepingHeaders(
            request, decoding: decoding, scope: scope, operationName: operationName
        )
    }

    /// A profile-scoped GET whose `304 Not Modified` is an answer rather than
    /// an error: conditional reads (library job polling) keep the caller's
    /// `If-None-Match` and need the response's `ETag` and `Retry-After` beside
    /// the body. The exchange is recorded by the caller once it has decoded
    /// (or recognised the `304`).
    func respondAllowingNotModified(
        _ request: URLRequest, scope: ProfileScope, operationName: String? = nil
    ) async throws -> SiloDiagnosticHTTPResponse {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyProfileHeaders(&request, scope: scope)
        let response = try await diagnostics.send(
            request, session: session, context: .profile(scope), operationName: operationName
        )
        if (200..<300).contains(response.status) || response.status == 304 {
            return response
        }
        throw diagnostics.httpFailureError(for: response)
    }

    /// A profile-scoped write that answers no content (204), returning its
    /// response's `ETag` when the server sent one.
    func sendWithoutResponseReturningETag(
        _ request: URLRequest, scope: ProfileScope, operationName: String? = nil
    ) async throws -> String? {
        var request = request
        applyProfileHeaders(&request, scope: scope)
        let response = try await perform(request, scope: scope, operationName: operationName, decodesBody: false)
        return response.etag
    }
}
