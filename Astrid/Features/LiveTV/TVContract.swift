//
//  TVContract.swift
//  Astrid
//
//  The TV documents Astrid reads: `docs/tv-api.md` and the `TV*` schemas in
//  `contracts/api/v2/openapi.json` of https://github.com/Silo-Server/silo-server
//  (inspected 2026-12-26). The contract is additive, so unknown members and
//  unknown string values never fail a decode.
//

import Foundation

/// An RFC 3339 instant, with or without fractional seconds.
nonisolated struct TVInstant: Decodable, Equatable, Sendable {
    let date: Date

    init(_ date: Date) { self.date = date }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let date = Self.parse(raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an RFC 3339 instant")
        }
        self.date = date
    }

    static func parse(_ raw: String) -> Date? {
        (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(raw, strategy: .iso8601))
    }

    static func string(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// `getTVCapabilities` for the acting profile.
nonisolated struct TVCapability: Decodable, Equatable, Sendable {
    /// `available`, `disabled` or `not_configured`.
    let state: String
    let allowed: Bool
    var supportedModes: [String] = []
    var homeRows: Bool = false
    var liveStallReports: Bool = false
    var liveQuickStart = false
    var liveDirect = false
    var liveHEVC: Bool = false
    /// Present only on a server that offers the `tv.live_buffer_seconds` setting.
    var liveBufferDefaultSeconds: Int?

    var isAvailable: Bool { state == "available" && allowed }
    var playsLiveSources: Bool { supportedModes.contains("live") }

    private enum CodingKeys: String, CodingKey {
        case state, allowed
        case supportedModes = "supported_modes", homeRows = "home_rows"
        case liveQuickStart = "live_quick_start"
        case liveDirect = "live_direct"
        case liveStallReports = "live_stall_reports", liveHEVC = "live_hevc"
        case liveBufferDefaultSeconds = "live_buffer_default_seconds"
    }

    init(
        state: String, allowed: Bool, supportedModes: [String] = [], homeRows: Bool = false,
        liveStallReports: Bool = false, liveHEVC: Bool = false, liveBufferDefaultSeconds: Int? = nil
    ) {
        self.state = state
        self.allowed = allowed
        self.supportedModes = supportedModes
        self.homeRows = homeRows
        self.liveStallReports = liveStallReports
        self.liveHEVC = liveHEVC
        self.liveBufferDefaultSeconds = liveBufferDefaultSeconds
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        state = try values.decode(String.self, forKey: .state)
        allowed = try values.decodeIfPresent(Bool.self, forKey: .allowed) ?? false
        supportedModes = try values.decodeIfPresent([String].self, forKey: .supportedModes) ?? []
        homeRows = try values.decodeIfPresent(Bool.self, forKey: .homeRows) ?? false
        liveStallReports = try values.decodeIfPresent(Bool.self, forKey: .liveStallReports) ?? false
        liveQuickStart = try values.decodeIfPresent(Bool.self, forKey: .liveQuickStart) ?? false
        liveDirect = try values.decodeIfPresent(Bool.self, forKey: .liveDirect) ?? false
        liveHEVC = try values.decodeIfPresent(Bool.self, forKey: .liveHEVC) ?? false
        liveBufferDefaultSeconds = try values.decodeIfPresent(Int.self, forKey: .liveBufferDefaultSeconds)
    }
}

/// One channel as the acting profile sees it. `id` is its identity; two
/// channels can share a number.
nonisolated struct TVChannel: Decodable, Equatable, Sendable {
    /// What a searched channel was found by.
    struct Match: Decodable, Equatable, Sendable {
        /// `channel`, `program` or `upcoming`.
        let basis: String
        var programTitle: String?
        var programStartAt: TVInstant?
    }

    let id: String
    var number: String?
    let name: String
    /// `scheduled` or `live`.
    let mode: String
    var group: String?
    var color: String?
    var logoURL: String?
    /// `light` or `dark` art, for the plate behind the logo.
    var logoTone: String?
    var onScreenLogo: TVOnScreenLogo?
    var onScreenLogoURL: String?
    var unplayable: String?
    let favorite: Bool
    let listed: Bool
    var matched: Match?

    private enum CodingKeys: String, CodingKey {
        case id, number, name, mode, group, color, unplayable, favorite, listed, matched
        case logoURL = "logo_url", logoTone = "logo_tone"
        case onScreenLogo = "on_screen_logo", onScreenLogoURL = "on_screen_logo_url"
    }
}

nonisolated struct TVProgram: Decodable, Equatable, Sendable {
    struct Credit: Decodable, Equatable, Sendable {
        let role: String
        let name: String
    }

    let id: String
    let channelID: String
    let startAt: TVInstant
    let endAt: TVInstant
    let title: String
    var subtitle: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var year: Int?
    var categories: [String]?
    var rating: String?
    var isLive: Bool?
    var isNew: Bool?
    var isPremiere: Bool?
    var starRating: String?
    var kind: String?
    var imageURL: String?
    var mediaItemID: String?
    /// `none` for a live channel's time that no guide covers.
    var listing: String?
    var description: String?
    var credits: [Credit]?

    /// The title is the channel's own name: no guide says what is on.
    var isUnlisted: Bool { listing == "none" }

    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, year, categories, rating, kind, listing, description, credits
        case channelID = "channel_id", startAt = "start_at", endAt = "end_at"
        case seasonNumber = "season_number", episodeNumber = "episode_number"
        case isLive = "is_live", isNew = "is_new", isPremiere = "is_premiere"
        case starRating = "star_rating", imageURL = "image_url", mediaItemID = "media_item_id"
    }
}

/// What the catalogue shows of the item a scheduled programme plays.
nonisolated struct TVProgramSummary: Decodable, Equatable, Sendable {
    let mediaItemID: String
    /// `movie` or `episode`.
    let type: String
    let title: String
    var seriesTitle: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var year: Int?
    var contentRating: String?
    var genres: [String]?
    var overview: String?
    var backdropURL: String?
    var posterURL: String?

    private enum CodingKeys: String, CodingKey {
        case type, title, year, genres, overview
        case mediaItemID = "media_item_id", seriesTitle = "series_title"
        case seasonNumber = "season_number", episodeNumber = "episode_number"
        case contentRating = "content_rating", backdropURL = "backdrop_url", posterURL = "poster_url"
    }
}

/// How the player draws a scheduled channel's logo over the picture.
nonisolated struct TVOnScreenLogo: Decodable, Equatable, Sendable {
    let enabled: Bool
    let corner: String
    let anchor: String
    let style: String
    let widthPercent: Double
    let marginXPercent: Double
    let marginYPercent: Double
    let opacityPercent: Double
    let everySeconds: Double
    let showSeconds: Double
    let avoidCredits: Bool
    let showOnTune: Bool

    private enum CodingKeys: String, CodingKey {
        case enabled, corner, anchor, style
        case widthPercent = "width_percent", marginXPercent = "margin_x_percent"
        case marginYPercent = "margin_y_percent", opacityPercent = "opacity_percent"
        case everySeconds = "every_seconds", showSeconds = "show_seconds"
        case avoidCredits = "avoid_credits", showOnTune = "show_on_tune"
    }
}

nonisolated struct TVListPosition: Decodable, Equatable, Sendable {
    let offset: Int
    let total: Int
}

nonisolated struct TVPageInfo: Decodable, Equatable, Sendable {
    let hasMore: Bool
    private enum CodingKeys: String, CodingKey { case hasMore = "has_more" }
}

nonisolated struct TVOnNowPage: Decodable, Equatable, Sendable {
    struct Slot: Decodable, Equatable, Sendable {
        let program: TVProgram
        var summary: TVProgramSummary?
    }

    struct Item: Decodable, Equatable, Sendable {
        let channel: TVChannel
        var now: Slot?
        var next: Slot?
        var upcoming: [Slot]?
    }

    let items: [Item]
    let page: TVPageInfo
    let position: TVListPosition?
    let lineupRevision: String
    var searchRevision: String?
    var searchPartial: Bool?
    let serverTime: TVInstant
    let timezone: String

    private enum CodingKeys: String, CodingKey {
        case items, page, position, timezone
        case lineupRevision = "lineup_revision", searchRevision = "search_revision"
        case searchPartial = "search_partial", serverTime = "server_time"
    }
}

nonisolated struct TVGuidePage: Decodable, Equatable, Sendable {
    struct Block: Decodable, Equatable, Sendable {
        let startAt: TVInstant
        let endAt: TVInstant
        let programCount: Int
    }

    struct Cell: Decodable, Equatable, Sendable {
        let startAt: TVInstant
        let endAt: TVInstant
        /// `program`, `block` or `unavailable`.
        let status: String
        var program: TVProgram?
        var block: Block?
    }

    struct Row: Decodable, Equatable, Sendable {
        let channel: TVChannel
        var cells: [Cell]
    }

    var items: [Row]
    let page: TVPageInfo
    let position: TVListPosition?
    let lineupRevision: String
    var searchRevision: String?
    var searchPartial: Bool?
    let start: TVInstant
    let end: TVInstant
    let serverTime: TVInstant
    let timezone: String

    private enum CodingKeys: String, CodingKey {
        case items, page, position, start, end, timezone
        case lineupRevision = "lineup_revision", searchRevision = "search_revision"
        case searchPartial = "search_partial", serverTime = "server_time"
    }
}

nonisolated struct TVCollections: Decodable, Equatable, Sendable {
    struct Item: Decodable, Equatable, Sendable {
        let id: String
        let name: String
        let channelCount: Int
        let hidden: Bool
    }

    let items: [Item]
    let lineupRevision: String
    private enum CodingKeys: String, CodingKey { case items, lineupRevision = "lineup_revision" }
}

nonisolated struct TVGroups: Decodable, Equatable, Sendable {
    struct Item: Decodable, Equatable, Sendable {
        let name: String
        let channelCount: Int
    }

    let items: [Item]
}

/// `tuneTVChannel`: a read. It starts nothing.
nonisolated struct TVTune: Decodable, Equatable, Sendable {
    /// `on_air`, `unavailable` or `session_required`.
    let status: String
    let serverTime: TVInstant
    let lineupRevision: String
    var fileID: String?
    var mediaItemID: String?
    var startPositionSeconds: Double?
    var slotEndAt: TVInstant?
    var program: TVProgram?
    var retryAfterSeconds: Double?

    private enum CodingKeys: String, CodingKey {
        case status, program
        case serverTime = "server_time", lineupRevision = "lineup_revision", fileID = "file_id"
        case mediaItemID = "media_item_id", startPositionSeconds = "start_position_seconds"
        case slotEndAt = "slot_end_at", retryAfterSeconds = "retry_after_seconds"
    }
}

/// One On Now row among the Home sections.
nonisolated struct TVHomeRow: Codable, Equatable, Sendable {
    let id: String
    let title: String
    /// `favorites`, `collection` or `group`.
    let source: String
    var collectionID: String?
    var group: String?
    let itemLimit: Int
    /// The Home section it stands after, or nil for the top.
    var after: String?
    let own: Bool
    let hidden: Bool
    var available: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, title, source, group, after, own, hidden, available
        case collectionID = "collection_id", itemLimit = "item_limit"
    }
}

nonisolated struct TVHomeRows: Decodable, Equatable, Sendable {
    let items: [TVHomeRow]
}

nonisolated extension TVChannel.Match {
    fileprivate enum CodingKeys: String, CodingKey {
        case basis = "by", programTitle = "program_title", programStartAt = "program_start_at"
    }
}

nonisolated extension TVGuidePage.Block {
    fileprivate enum CodingKeys: String, CodingKey {
        case startAt = "start_at", endAt = "end_at", programCount = "program_count"
    }
}

nonisolated extension TVGuidePage.Cell {
    fileprivate enum CodingKeys: String, CodingKey {
        case status, program, block, startAt = "start_at", endAt = "end_at"
    }
}

nonisolated extension TVCollections.Item {
    fileprivate enum CodingKeys: String, CodingKey {
        case id, name, hidden, channelCount = "channel_count"
    }
}

nonisolated extension TVGroups.Item {
    fileprivate enum CodingKeys: String, CodingKey {
        case name, channelCount = "channel_count"
    }
}
