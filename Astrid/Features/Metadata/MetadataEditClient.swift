//
//  MetadataEditClient.swift
//  Astrid
//
//  The Silo v2 metadata-curation operations behind the "Edit Metadata…" title
//  action: the partial metadata edit (`updateAdminItemMetadata`), provider
//  refresh (`refreshAdminItemMetadata`), provider match repair
//  (`getAdminItemMatchHints`, `searchAdminItemMatches`, `applyAdminItemMatch`)
//  and the capability document that gates them (`getAdminCatalogCapabilities`).
//
//  Every shape follows `contracts/api/v2/openapi.json` and
//  `docs/admin-catalog-api.md`. Administrators and accounts holding the
//  `metadata_curation` permission may call them; a profile that may not gets
//  `403 permission_denied`, which the dialog reports rather than promising.
//

import Foundation

// The match-repair wire shapes live in MetadataEditWire.swift.

// MARK: - Capabilities

/// `getAdminCatalogCapabilities`: the metadata-curation routes this caller may
/// use. Only the fields the editor reads are kept.
nonisolated struct AdminCatalogCapabilities: Decodable, Equatable, Sendable {
    let allowed: Bool
    /// `available`, `disabled`, `not_configured` or `unsupported`.
    let state: String
    /// `getAdminItemMatchHints` is served.
    let itemMatchHints: Bool
    /// `refreshAdminItemMetadata` accepts `mode: "reset"`.
    let itemMetadataReset: Bool
    /// `locked_fields` takes one lock per image slot (14 poster, 15 backdrop,
    /// 16 logo, 17 episode still).
    let imageSlotLocks: Bool
    /// An episode's image list offers stills and an upload accepts `still`.
    let episodeStills: Bool

    private enum CodingKeys: String, CodingKey {
        case allowed, state
        case itemMatchHints = "item_match_hints"
        case itemMetadataReset = "item_metadata_reset"
        case imageSlotLocks = "image_slot_locks"
        case episodeStills = "episode_stills"
    }

    init(
        allowed: Bool,
        state: String,
        itemMatchHints: Bool = false,
        itemMetadataReset: Bool = false,
        imageSlotLocks: Bool = false,
        episodeStills: Bool = false
    ) {
        self.allowed = allowed
        self.state = state
        self.itemMatchHints = itemMatchHints
        self.itemMetadataReset = itemMetadataReset
        self.imageSlotLocks = imageSlotLocks
        self.episodeStills = episodeStills
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        allowed = try container.decodeIfPresent(Bool.self, forKey: .allowed) ?? false
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "unsupported"
        itemMatchHints = try container.decodeIfPresent(Bool.self, forKey: .itemMatchHints) ?? false
        itemMetadataReset = try container.decodeIfPresent(Bool.self, forKey: .itemMetadataReset) ?? false
        imageSlotLocks = try container.decodeIfPresent(Bool.self, forKey: .imageSlotLocks) ?? false
        episodeStills = try container.decodeIfPresent(Bool.self, forKey: .episodeStills) ?? false
    }

    /// What to assume of a curator who is not an administrator. Silo lets them
    /// edit, refresh and reset, but only an administrator may read the
    /// capability document (`docs/admin-catalog-api.md`), so they find out what
    /// the server supports by asking.
    static let delegated = AdminCatalogCapabilities(
        allowed: true, state: "available", itemMatchHints: true, itemMetadataReset: true)

    /// The caller may open the metadata editor.
    var canCurate: Bool { allowed && state != "unsupported" }
}

// MARK: - Metadata edit body

/// `AdminItemMetadataUpdate` as a partial edit: every member the contract
/// names is optional. Omitted members preserve stored values; a member set to
/// `.clear` sends an explicit `null`, which clears nullable fields and is
/// ignored for the rest. A `.value` always sends the value, including an empty
/// string, zero or an empty array.
nonisolated struct MetadataEditBody: Encodable, Sendable {
    /// A member's outgoing value: sent, explicitly cleared (null), or omitted.
    enum Field<Value: Encodable & Sendable>: Sendable {
        case omit
        case value(Value)
        case clear
    }

    var title: Field<String> = .omit
    var sortTitle: Field<String> = .omit
    var originalTitle: Field<String> = .omit
    var overview: Field<String> = .omit
    var tagline: Field<String> = .omit
    var year: Field<Int> = .omit
    var releaseDate: Field<String> = .omit
    var firstAirDate: Field<String> = .omit
    var lastAirDate: Field<String> = .omit
    var airDate: Field<String> = .omit
    var airTime: Field<String> = .omit
    var airTimezone: Field<String> = .omit
    var runtime: Field<Int> = .omit
    var contentRating: Field<String> = .omit
    var genres: Field<[String]> = .omit
    var studios: Field<[String]> = .omit
    var networks: Field<[String]> = .omit
    var countries: Field<[String]> = .omit
    var ratingImdb: Field<Double> = .omit
    var ratingTmdb: Field<Double> = .omit
    var ratingRTCritic: Field<Int> = .omit
    var ratingRTAudience: Field<Int> = .omit
    var imdbID: Field<String> = .omit
    var tmdbID: Field<String> = .omit
    var tvdbID: Field<String> = .omit
    var seasonNumber: Field<Int> = .omit
    var episodeNumber: Field<Int> = .omit
    var lockedFields: Field<[Int]> = .omit

    private enum CodingKeys: String, CodingKey {
        case title
        case sortTitle = "sort_title"
        case originalTitle = "original_title"
        case overview
        case tagline
        case year
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case lastAirDate = "last_air_date"
        case airDate = "air_date"
        case airTime = "air_time"
        case airTimezone = "air_timezone"
        case runtime
        case contentRating = "content_rating"
        case genres, studios, networks, countries
        case ratingImdb = "rating_imdb"
        case ratingTmdb = "rating_tmdb"
        case ratingRTCritic = "rating_rt_critic"
        case ratingRTAudience = "rating_rt_audience"
        case imdbID = "imdb_id"
        case tmdbID = "tmdb_id"
        case tvdbID = "tvdb_id"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case lockedFields = "locked_fields"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeField(title, forKey: .title)
        try container.encodeField(sortTitle, forKey: .sortTitle)
        try container.encodeField(originalTitle, forKey: .originalTitle)
        try container.encodeField(overview, forKey: .overview)
        try container.encodeField(tagline, forKey: .tagline)
        try container.encodeField(year, forKey: .year)
        try container.encodeField(releaseDate, forKey: .releaseDate)
        try container.encodeField(firstAirDate, forKey: .firstAirDate)
        try container.encodeField(lastAirDate, forKey: .lastAirDate)
        try container.encodeField(airDate, forKey: .airDate)
        try container.encodeField(airTime, forKey: .airTime)
        try container.encodeField(airTimezone, forKey: .airTimezone)
        try container.encodeField(runtime, forKey: .runtime)
        try container.encodeField(contentRating, forKey: .contentRating)
        try container.encodeField(genres, forKey: .genres)
        try container.encodeField(studios, forKey: .studios)
        try container.encodeField(networks, forKey: .networks)
        try container.encodeField(countries, forKey: .countries)
        try container.encodeField(ratingImdb, forKey: .ratingImdb)
        try container.encodeField(ratingTmdb, forKey: .ratingTmdb)
        try container.encodeField(ratingRTCritic, forKey: .ratingRTCritic)
        try container.encodeField(ratingRTAudience, forKey: .ratingRTAudience)
        try container.encodeField(imdbID, forKey: .imdbID)
        try container.encodeField(tmdbID, forKey: .tmdbID)
        try container.encodeField(tvdbID, forKey: .tvdbID)
        try container.encodeField(seasonNumber, forKey: .seasonNumber)
        try container.encodeField(episodeNumber, forKey: .episodeNumber)
        try container.encodeField(lockedFields, forKey: .lockedFields)
    }

    /// Names of the members this edit sends, for the dialog's "what changed"
    /// summary and for tests.
    var sentKeys: [String] {
        let mirror = Mirror(reflecting: self)
        return mirror.children.compactMap { child in
            guard let field = child.value as? AnyOmittableField, !field.isOmitted else { return nil }
            return child.label
        }.sorted()
    }

    /// Whether nothing at all would be sent.
    var isEmpty: Bool { sentKeys.isEmpty }
}

/// Type-erased `isOmitted` for `MetadataEditBody.sentKeys`.
nonisolated protocol AnyOmittableField {
    var isOmitted: Bool { get }
}

extension MetadataEditBody.Field: AnyOmittableField {
    var isOmitted: Bool {
        if case .omit = self { return true }
        return false
    }
}

extension KeyedEncodingContainer {
    mutating func encodeField<Value: Encodable & Sendable>(
        _ field: MetadataEditBody.Field<Value>,
        forKey key: KeyedEncodingContainer<K>.Key
    ) throws {
        switch field {
        case .omit: break
        case .value(let value): try encode(value, forKey: key)
        case .clear: try encodeNil(forKey: key)
        }
    }
}

/// `refreshAdminItemMetadata` body: which files to scan and how thoroughly.
nonisolated struct MetadataRefreshBody: Encodable, Equatable, Sendable {
    enum Mode: String, Encodable, Sendable {
        /// Rescan the item's folder and refresh its metadata.
        case quick
        /// Rebuild from files first (clears file links and rescans).
        case complete
        /// Reset to Provider: quick refresh that also clears locks and empty
        /// provider fields. Needs `item_metadata_reset`.
        case reset
    }

    var libraryID: String?
    var mode: Mode

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case mode
    }
}

// MARK: - Protocols

/// The metadata-curation operations the edit dialog needs.
nonisolated protocol MetadataEditClientProtocol: Sendable {
    func adminCapabilities(_ scope: ProfileScope) async throws -> AdminCatalogCapabilities
    /// `updateAdminItemMetadata`: the partial edit, answering the refreshed
    /// catalog detail.
    func updateMetadata(
        itemID: String, body: MetadataEditBody, _ scope: ProfileScope
    ) async throws -> MetadataAdminDetail
    func matchHints(
        itemID: String, libraryID: String?, _ scope: ProfileScope
    ) async throws -> ItemMatchHints
    func searchMatches(
        itemID: String, body: ItemMatchSearchBody, _ scope: ProfileScope
    ) async throws -> MatchCandidates
    func applyMatch(
        itemID: String, body: ApplyMatchBody, _ scope: ProfileScope
    ) async throws -> AppliedMatch
    /// Re-reads one catalog item (`getCatalogItem`) after a refresh or match.
    func metadataDetail(itemID: String, _ scope: ProfileScope) async throws -> MetadataAdminDetail
    /// `listAdminItemImages`: one page of image choices for the item.
    func itemImages(
        itemID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> ItemImagesPage
    /// `applyAdminItemImage`: picks one offered image for a slot.
    func applyItemImage(
        itemID: String, body: ApplyItemImageBody, _ scope: ProfileScope
    ) async throws -> AppliedItemImage
    /// `uploadAdminItemImage`: uploads a JPEG/PNG/WebP as the slot's local artwork.
    func uploadItemImage(
        itemID: String, upload: ItemImageUpload, _ scope: ProfileScope
    ) async throws -> AppliedItemImage
}

extension MetadataEditClientProtocol {
    /// The capabilities to edit with, or nil when the server did not say.
    func curationCapabilities(_ scope: ProfileScope) async -> AdminCatalogCapabilities? {
        do {
            return try await adminCapabilities(scope)
        } catch let error as SiloAPIError {
            guard case .problem(let problem) = error, problem.status == 403 else { return nil }
            return .delegated
        } catch {
            return nil
        }
    }
}

// MARK: - Client

extension HomeClient: MetadataEditClientProtocol {
    func adminCapabilities(_ scope: ProfileScope) async throws -> AdminCatalogCapabilities {
        try await get(
            SiloRequestURL.make(entryPoint: .adminCatalogCapabilities, baseURL: scope.baseURL),
            scope: scope,
            decoding: AdminCatalogCapabilities.self
        )
    }

    func updateMetadata(
        itemID: String, body: MetadataEditBody, _ scope: ProfileScope
    ) async throws -> MetadataAdminDetail {
        let value = try await sendJSON(
            "PATCH",
            url: TitleRequestURL.metadataAdminEdit(itemID: itemID, baseURL: scope.baseURL),
            body: body,
            scope: scope,
            decoding: MetadataAdminDetail.self
        )
        return value
    }

    func matchHints(
        itemID: String, libraryID: String?, _ scope: ProfileScope
    ) async throws -> ItemMatchHints {
        var components = URLComponents(
            url: TitleRequestURL.metadataAdminMatchHints(itemID: itemID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        if let libraryID, !libraryID.isEmpty {
            components?.queryItems = [URLQueryItem(name: "library_id", value: libraryID)]
        }
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: ItemMatchHints.self)
    }

    func searchMatches(
        itemID: String, body: ItemMatchSearchBody, _ scope: ProfileScope
    ) async throws -> MatchCandidates {
        try await sendJSON(
            "POST",
            url: TitleRequestURL.metadataAdminMatchSearch(itemID: itemID, baseURL: scope.baseURL),
            body: body,
            scope: scope,
            decoding: MatchCandidates.self
        )
    }

    func applyMatch(
        itemID: String, body: ApplyMatchBody, _ scope: ProfileScope
    ) async throws -> AppliedMatch {
        try await sendJSON(
            "POST",
            url: TitleRequestURL.metadataAdminMatchApply(itemID: itemID, baseURL: scope.baseURL),
            body: body,
            scope: scope,
            decoding: AppliedMatch.self
        )
    }

    func metadataDetail(itemID: String, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        try await get(
            TitleRequestURL.item(itemID: itemID, baseURL: scope.baseURL),
            scope: scope,
            decoding: MetadataAdminDetail.self
        )
    }

    func itemImages(
        itemID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> ItemImagesPage {
        var components = URLComponents(
            url: TitleRequestURL.metadataAdminImages(itemID: itemID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: ItemImagesPage.self)
    }

    func applyItemImage(
        itemID: String, body: ApplyItemImageBody, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        try await sendJSON(
            "POST",
            url: TitleRequestURL.metadataAdminImagesApply(itemID: itemID, baseURL: scope.baseURL),
            body: body,
            scope: scope,
            decoding: AppliedItemImage.self
        )
    }

    func uploadItemImage(
        itemID: String, upload: ItemImageUpload, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        let boundary = "astrid-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        appendField("type", upload.type)
        body.append(Data("--\(boundary)\r\n".utf8))
        let safeName = upload.filename.replacingOccurrences(of: "\"", with: "")
        body.append(Data(
            "Content-Disposition: form-data; name=\"image\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(upload.contentType)\r\n\r\n".utf8))
        body.append(upload.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: TitleRequestURL.metadataAdminImagesUpload(itemID: itemID, baseURL: scope.baseURL))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await sendJSONRequest(request, scope: scope, decoding: AppliedItemImage.self)
    }

    /// A profile-scoped JSON write with a response body.
    private func sendJSON<Body: Encodable, Value: Decodable>(
        _ method: String,
        url: URL,
        body: Body,
        scope: ProfileScope,
        decoding: Value.Type
    ) async throws -> Value {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try SiloDiagnostics.shared.encodeBody(
            body, method: method, url: url, context: .profile(scope)
        )
        return try await sendJSONRequest(request, scope: scope, decoding: Value.self)
    }
}
