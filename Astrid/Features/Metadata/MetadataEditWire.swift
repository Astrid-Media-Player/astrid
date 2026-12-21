//
//  MetadataEditWire.swift
//  Astrid
//
//  The match-repair wire shapes for metadata curation: scanner hints,
//  provider search results and the applied-match answer.
//

import Foundation

// MARK: - Match repair shapes

/// `getAdminItemMatchHints`: the title, year and provider IDs the scanner read
/// from the item's folder and file names.
nonisolated struct ItemMatchHints: Decodable, Equatable, Sendable {
    let title: String
    /// 0 when the scanner found no year.
    let year: Int
    /// Tagged provider IDs keyed by provider (`tmdb`, `imdb`, `tvdb`).
    let providerIDs: [String: String]

    private enum CodingKeys: String, CodingKey {
        case title, year
        case providerIDs = "provider_ids"
    }

    init(title: String, year: Int, providerIDs: [String: String] = [:]) {
        self.title = title
        self.year = year
        self.providerIDs = providerIDs
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        year = try container.decodeIfPresent(Int.self, forKey: .year) ?? 0
        providerIDs = try container.decodeIfPresent([String: String].self, forKey: .providerIDs) ?? [:]
    }
}

/// `searchAdminItemMatches` body. Empty strings and absent fields fall back to
/// the item's own values on the server.
nonisolated struct ItemMatchSearchBody: Encodable, Equatable, Sendable {
    var title: String?
    var year: Int?
    var imdbID: String?
    var tmdbID: String?
    var tvdbID: String?
    /// Provider IDs for non-video items, keyed by provider (`isbn`, …).
    var providerIDs: [String: String]?
    var libraryID: String?
    var limit: Int?

    private enum CodingKeys: String, CodingKey {
        case title, year, limit
        case imdbID = "imdb_id"
        case tmdbID = "tmdb_id"
        case tvdbID = "tvdb_id"
        case providerIDs = "provider_ids"
        case libraryID = "library_id"
    }
}

/// One provider-ranked match candidate (`MatchCandidate`).
nonisolated struct MatchCandidate: Decodable, Equatable, Sendable, Identifiable {
    let title: String
    let year: Int
    let contentType: String
    let matchedTitle: String?
    let originalTitle: String?
    let overview: String?
    let imageURL: String?
    let providerIDs: [String: String]
    let sources: [String]
    let matchScore: Double?
    let matchReasons: [String]
    let agreementHints: [String]

    var id: String {
        let ids = providerIDs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        return "\(contentType)|\(title)|\(year)|\(ids)"
    }

    private enum CodingKeys: String, CodingKey {
        case title, year, overview, sources
        case contentType = "content_type"
        case matchedTitle = "matched_title"
        case originalTitle = "original_title"
        case imageURL = "image_url"
        case providerIDs = "provider_ids"
        case matchScore = "match_score"
        case matchReasons = "match_reasons"
        case agreementHints = "agreement_hints"
    }

    init(
        title: String,
        year: Int,
        contentType: String,
        matchedTitle: String? = nil,
        originalTitle: String? = nil,
        overview: String? = nil,
        imageURL: String? = nil,
        providerIDs: [String: String],
        sources: [String] = [],
        matchScore: Double? = nil,
        matchReasons: [String] = [],
        agreementHints: [String] = []
    ) {
        self.title = title
        self.year = year
        self.contentType = contentType
        self.matchedTitle = matchedTitle
        self.originalTitle = originalTitle
        self.overview = overview
        self.imageURL = imageURL
        self.providerIDs = providerIDs
        self.sources = sources
        self.matchScore = matchScore
        self.matchReasons = matchReasons
        self.agreementHints = agreementHints
    }

    init(providerIDs: [String: String]) {
        title = ""
        year = 0
        contentType = ""
        matchedTitle = nil
        originalTitle = nil
        overview = nil
        imageURL = nil
        self.providerIDs = providerIDs
        sources = []
        matchScore = nil
        matchReasons = []
        agreementHints = []
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        year = try container.decodeIfPresent(Int.self, forKey: .year) ?? 0
        contentType = try container.decodeIfPresent(String.self, forKey: .contentType) ?? ""
        matchedTitle = try container.decodeIfPresent(String.self, forKey: .matchedTitle)
        originalTitle = try container.decodeIfPresent(String.self, forKey: .originalTitle)
        overview = try container.decodeIfPresent(String.self, forKey: .overview)
        imageURL = try container.decodeIfPresent(String.self, forKey: .imageURL)
        providerIDs = try container.decodeIfPresent([String: String].self, forKey: .providerIDs) ?? [:]
        sources = try container.decodeIfPresent([String].self, forKey: .sources) ?? []
        matchScore = try container.decodeIfPresent(Double.self, forKey: .matchScore)
        matchReasons = try container.decodeIfPresent([String].self, forKey: .matchReasons) ?? []
        agreementHints = try container.decodeIfPresent([String].self, forKey: .agreementHints) ?? []
    }
}

/// `AdminMatchCandidates`.
nonisolated struct MatchCandidates: Decodable, Equatable, Sendable {
    let candidates: [MatchCandidate]
    /// More candidates exist than were returned; refine the search.
    let truncated: Bool

    private enum CodingKeys: String, CodingKey { case candidates, truncated }

    init(candidates: [MatchCandidate], truncated: Bool) {
        self.candidates = candidates
        self.truncated = truncated
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        candidates = try container.decodeIfPresent([MatchCandidate].self, forKey: .candidates) ?? []
        truncated = try container.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
    }
}

/// `applyAdminItemMatch` body: the chosen provider's IDs, and optionally the
/// library whose files are being rematched.
nonisolated struct ApplyMatchBody: Encodable, Equatable, Sendable {
    let providerIDs: [String: String]
    let libraryID: String?

    private enum CodingKeys: String, CodingKey {
        case providerIDs = "provider_ids"
        case libraryID = "library_id"
    }
}

/// `AdminMatchApplied`: the item's new identity (`content_id` differs from the
/// path ID when the item moved) and whether anything changed.
nonisolated struct AppliedMatch: Decodable, Equatable, Sendable {
    let contentID: String
    let updated: Bool

    private enum CodingKeys: String, CodingKey {
        case contentID = "content_id"
        case updated
    }
}

// MARK: - Item image selection

/// One image choice for an item (`ItemImageEntry`): a provider's image, a
/// local sidecar/uploaded image, keyed by `original_url` to apply.
nonisolated struct ItemImageChoice: Decodable, Equatable, Sendable, Identifiable {
    let providerID: String
    /// A preview: a fetchable URL, a `data:` URI, or the provider's value.
    let url: String
    /// The value sent back unchanged to apply the image.
    let originalURL: String
    /// `poster`, `backdrop`, `logo` or `still`.
    let type: String
    /// Empty when textless or unknown.
    let language: String
    let width: Int
    let height: Int
    let rating: Double

    var id: String { "\(providerID)|\(type)|\(originalURL)" }

    private enum CodingKeys: String, CodingKey {
        case providerID = "provider_id"
        case url
        case originalURL = "original_url"
        case type, language, width, height, rating
    }

    init(
        providerID: String, url: String, originalURL: String, type: String,
        language: String = "", width: Int = 0, height: Int = 0, rating: Double = 0
    ) {
        self.providerID = providerID
        self.url = url
        self.originalURL = originalURL
        self.type = type
        self.language = language
        self.width = width
        self.height = height
        self.rating = rating
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        providerID = try container.decodeIfPresent(String.self, forKey: .providerID) ?? ""
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        originalURL = try container.decodeIfPresent(String.self, forKey: .originalURL) ?? ""
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? ""
        width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
        rating = try container.decodeIfPresent(Double.self, forKey: .rating) ?? 0
    }
}

/// The item's currently stored artwork references (`CurrentImages`). These
/// are stored references, not necessarily fetchable URLs.
nonisolated struct CurrentItemImages: Decodable, Equatable, Sendable {
    let posterURL: String?
    let backdropURL: String?
    let logoURL: String?
    let stillURL: String?

    private enum CodingKeys: String, CodingKey {
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case logoURL = "logo_url"
        case stillURL = "still_url"
    }

    init(posterURL: String? = nil, backdropURL: String? = nil, logoURL: String? = nil, stillURL: String? = nil) {
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.logoURL = logoURL
        self.stillURL = stillURL
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        posterURL = try container.decodeIfPresent(String.self, forKey: .posterURL)
        backdropURL = try container.decodeIfPresent(String.self, forKey: .backdropURL)
        logoURL = try container.decodeIfPresent(String.self, forKey: .logoURL)
        stillURL = try container.decodeIfPresent(String.self, forKey: .stillURL)
    }
}

/// `listAdminItemImages` (`AdminImagesPage`): one page of image choices plus
/// the current references and any provider errors.
nonisolated struct ItemImagesPage: Decodable, Equatable, Sendable {
    let items: [ItemImageChoice]
    let nextCursor: String?
    let current: CurrentItemImages
    /// Provider keyed generic failure messages (`chain`, `local`, a provider).
    let providerErrors: [String: String]

    private enum CodingKeys: String, CodingKey {
        case items, page, current
        case providerErrors = "provider_errors"
    }

    init(
        items: [ItemImageChoice], nextCursor: String? = nil,
        current: CurrentItemImages = CurrentItemImages(), providerErrors: [String: String] = [:]
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.current = current
        self.providerErrors = providerErrors
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([ItemImageChoice].self, forKey: .items) ?? []
        nextCursor = try container.decodeIfPresent(CatalogPageInfo.self, forKey: .page)?.nextCursor
        current = try container.decodeIfPresent(CurrentItemImages.self, forKey: .current) ?? CurrentItemImages()
        providerErrors = try container.decodeIfPresent([String: String].self, forKey: .providerErrors) ?? [:]
    }
}

/// `applyAdminItemImage` body: the chosen `original_url`, its slot type and
/// optional provider id.
nonisolated struct ApplyItemImageBody: Encodable, Equatable, Sendable {
    let originalURL: String
    let type: String
    let providerID: String?

    private enum CodingKeys: String, CodingKey {
        case originalURL = "original_url"
        case type
        case providerID = "provider_id"
    }
}

/// The bytes and slot of an image upload (`uploadAdminItemImage`).
nonisolated struct ItemImageUpload: Sendable {
    /// `poster`, `backdrop`, `logo` or `still`.
    let type: String
    let data: Data
    let filename: String
    let contentType: String
}

/// `AdminImageApplied`: the stored path and the item the image landed on.
nonisolated struct AppliedItemImage: Decodable, Equatable, Sendable {
    let contentID: String
    let storedPath: String
    let thumbhash: String
    let imageURL: String?
    let revision: String?

    private enum CodingKeys: String, CodingKey {
        case contentID = "content_id"
        case storedPath = "stored_path"
        case thumbhash
        case imageURL = "image_url"
        case revision
    }

    init(
        contentID: String, storedPath: String, thumbhash: String,
        imageURL: String? = nil, revision: String? = nil
    ) {
        self.contentID = contentID
        self.storedPath = storedPath
        self.thumbhash = thumbhash
        self.imageURL = imageURL
        self.revision = revision
    }
}
