//
//  WebLiveTVPayloads.swift
//  Astrid
//
//  The Live TV payloads the frontend draws, mirrored by the `LiveTV*` types in
//  Frontend/src/bridge/types.ts. Instants cross as epoch milliseconds on the
//  server's clock; `clockOffsetMs` turns this Mac's clock into it.
//

import Foundation

nonisolated struct WebLiveTVState: Encodable, Equatable, Sendable {
    /// `available`, `disabled`, `notConfigured`, `notAllowed`, `unsupported`,
    /// `error` or `unknown`.
    let availability: String
    /// Tuner and playlist channels play too, not only scheduled ones.
    let playsLiveSources: Bool
    let hasHomeRows: Bool
    var failure: WebLoadFailure?

    init(_ availability: LiveTVModel.Availability) {
        var name = "unknown"
        var capability: TVCapability?
        switch availability {
        case .unknown: break
        case .unsupported: name = "unsupported"
        case .failed(let loadFailure):
            name = "error"
            failure = WebLoadFailure(loadFailure)
        case .known(let known):
            capability = known
            name = switch known.state {
            case "available": known.allowed ? "available" : "notAllowed"
            case "disabled": "disabled"
            default: "notConfigured"
            }
        }
        self.availability = name
        playsLiveSources = capability?.playsLiveSources ?? false
        hasHomeRows = capability?.isAvailable == true && capability?.homeRows == true
    }
}

nonisolated struct WebLiveTVChannel: Encodable, Equatable, Sendable {
    let id: String
    let number: String?
    let name: String
    let isLive: Bool
    let group: String?
    let color: String?
    let logoURL: String?
    let logoTone: String?
    let isFavorite: Bool
    let isPlayable: Bool
    /// The programme a search found this channel by.
    let matchTitle: String?
    /// When that programme starts, for one that is still to come.
    let matchStartMs: Double?

    init(_ channel: TVChannel, baseURL: URL) {
        id = channel.id
        number = channel.number
        name = channel.name
        isLive = channel.mode == "live"
        group = channel.group
        color = channel.color
        logoURL = ArtworkURLResolver.displayString(channel.logoURL, against: baseURL)
        logoTone = channel.logoTone
        isFavorite = channel.favorite
        isPlayable = channel.unplayable == nil
        let match = channel.matched.flatMap { $0.basis == "channel" ? nil : $0 }
        matchTitle = match?.programTitle
        matchStartMs = match?.basis == "upcoming" ? match?.programStartAt?.date.epochMilliseconds : nil
    }
}

nonisolated struct WebLiveTVProgram: Encodable, Equatable, Sendable {
    let id: String
    let title: String
    /// The episode for a series, else genres and rating.
    let detail: String?
    let startMs: Double
    let endMs: Double
    let kind: String?
    let isNew: Bool
    let isLiveBroadcast: Bool
    let rating: String?
    let imageURL: String?
    /// The title's own lettering, to draw over the picture.
    let logoURL: String?
    let mediaItemID: String?
    /// No guide says what is on: the title is the channel's own name.
    let isUnlisted: Bool

    init(_ program: TVProgram, summary: TVProgramSummary?, baseURL: URL) {
        id = program.id
        title = TVText.heading(program, summary)
        let rating = summary?.contentRating ?? program.rating
        let facts = (summary?.genres ?? program.categories ?? []).prefix(2) + [rating].compactMap { $0 }
        detail = TVText.episodeLine(program, summary) ?? (facts.isEmpty ? nil : facts.joined(separator: " · "))
        startMs = program.startAt.date.epochMilliseconds
        endMs = program.endAt.date.epochMilliseconds
        kind = program.kind
        isNew = program.isNew == true || program.isPremiere == true
        isLiveBroadcast = program.isLive == true
        self.rating = rating
        imageURL = ArtworkURLResolver.displayString(summary?.backdropURL ?? program.imageURL, against: baseURL)
        logoURL = ArtworkURLResolver.displayString(summary?.logoURL, against: baseURL)
        mediaItemID = program.mediaItemID
        isUnlisted = program.isUnlisted
    }
}

nonisolated struct WebLiveTVItem: Encodable, Equatable, Sendable {
    let channel: WebLiveTVChannel
    let now: WebLiveTVProgram?
    let next: WebLiveTVProgram?

    init(_ item: TVOnNowPage.Item, baseURL: URL) {
        channel = WebLiveTVChannel(item.channel, baseURL: baseURL)
        now = item.now.map { WebLiveTVProgram($0.program, summary: $0.summary, baseURL: baseURL) }
        next = item.next.map { WebLiveTVProgram($0.program, summary: $0.summary, baseURL: baseURL) }
    }
}

/// Where a page stands in its list. Pages join only under one revision.
nonisolated struct WebLiveTVPage: Encodable, Equatable, Sendable {
    let offset: Int
    let total: Int
    let hasMore: Bool
    let revision: String
    /// The search ran before the server had read what is on: worth asking again.
    let isPartial: Bool
    let clockOffsetMs: Double
    let timeZone: String
}

nonisolated struct WebLiveTVOnNow: Encodable, Equatable, Sendable {
    let items: [WebLiveTVItem]
    let page: WebLiveTVPage
}

nonisolated struct WebLiveTVGuide: Encodable, Equatable, Sendable {
    struct Cell: Encodable, Equatable, Sendable {
        /// `program`, `block` or `unavailable`.
        let kind: String
        let startMs: Double
        let endMs: Double
        var program: WebLiveTVProgram?
        /// How many short programmes a block stands for.
        var count: Int?
    }

    struct Row: Encodable, Equatable, Sendable {
        let channel: WebLiveTVChannel
        let cells: [Cell]
    }

    let rows: [Row]
    let startMs: Double
    let endMs: Double
    let page: WebLiveTVPage

    static func cell(_ cell: TVGuidePage.Cell, baseURL: URL) -> Cell {
        let start = cell.startAt.date.epochMilliseconds
        let end = cell.endAt.date.epochMilliseconds
        // A status this build does not know shows as time with nothing on.
        if cell.status == "program", let program = cell.program {
            return Cell(kind: "program", startMs: start, endMs: end,
                        program: WebLiveTVProgram(program, summary: nil, baseURL: baseURL))
        }
        if cell.status == "block", let block = cell.block {
            return Cell(kind: "block", startMs: start, endMs: end, count: block.programCount)
        }
        return Cell(kind: "unavailable", startMs: start, endMs: end)
    }
}

nonisolated struct WebLiveTVLineup: Encodable, Equatable, Sendable {
    struct Collection: Encodable, Equatable, Sendable {
        let id: String
        let name: String
        let channelCount: Int
        let isHidden: Bool
    }

    struct Group: Encodable, Equatable, Sendable {
        let name: String
        let channelCount: Int
    }

    let collections: [Collection]
    let groups: [Group]
    /// The channel this Mac tuned last, while the profile may still watch it.
    let lastWatched: WebLiveTVItem?
    let clockOffsetMs: Double
    let timeZone: String
}

nonisolated struct WebLiveTVProgramDetail: Encodable, Equatable, Sendable {
    struct Credit: Encodable, Equatable, Sendable {
        let role: String
        let name: String
    }

    let program: WebLiveTVProgram
    let episode: String?
    let overview: String?
    let year: Int?
    let genres: [String]
    let starRating: String?
    let credits: [Credit]

    init(_ program: TVProgram, summary: TVProgramSummary?, baseURL: URL) {
        self.program = WebLiveTVProgram(program, summary: summary, baseURL: baseURL)
        episode = TVText.episodeLine(program, summary)
        overview = summary?.overview.map(Self.closed) ?? program.description
        year = summary?.year ?? program.year
        genres = summary?.genres ?? program.categories ?? []
        starRating = program.starRating
        credits = (program.credits ?? []).map { Credit(role: $0.role, name: $0.name) }
    }

    /// The server cuts a summary's overview at 280 characters, mid-word.
    private static func closed(_ overview: String) -> String {
        guard overview.count >= 280 else { return overview }
        let whole = overview.split(separator: " ").dropLast().joined(separator: " ")
        return whole + "…"
    }
}

/// One On Now row on Home, with its cards unless it is being edited.
nonisolated struct WebLiveTVHomeRow: Encodable, Equatable, Sendable {
    let id: String
    let title: String
    let source: String
    let collectionID: String?
    let group: String?
    let itemLimit: Int
    let after: String?
    let isOwn: Bool
    let isHidden: Bool
    let isAvailable: Bool
    let items: [WebLiveTVItem]

    init(_ row: TVHomeRow, items: [WebLiveTVItem] = []) {
        id = row.id
        title = row.title
        source = row.source
        collectionID = row.collectionID
        group = row.group
        itemLimit = row.itemLimit
        after = row.after
        isOwn = row.own
        isHidden = row.hidden
        isAvailable = row.available ?? true
        self.items = items
    }
}

nonisolated struct WebLiveTVHomeRows: Encodable, Equatable, Sendable {
    let rows: [WebLiveTVHomeRow]
    let clockOffsetMs: Double
    /// Sent back with an edit, so one made elsewhere meanwhile is not lost.
    var etag: String?
}

/// `tv.changed`: the schedule, or the lineup as well, moved on the server.
nonisolated struct WebLiveTVChanged: Encodable, Equatable, Sendable {
    let lineupChanged: Bool
}

extension Date {
    nonisolated var epochMilliseconds: Double { (timeIntervalSince1970 * 1000).rounded() }

    nonisolated init(epochMilliseconds: Double) { self.init(timeIntervalSince1970: epochMilliseconds / 1000) }
}

/// Live TV commands (see `WebSessionController+LiveTV`).
nonisolated extension WebBridgeCommands {
    static let liveTVState = "tv.state"
    static let liveTVLineup = "tv.lineup"
    static let liveTVOnNow = "tv.onNow"
    static let liveTVGuide = "tv.guide"
    static let liveTVProgram = "tv.program"
    static let liveTVWatch = "tv.watch"
    static let liveTVSetFavorite = "tv.setFavorite"
    static let liveTVSetCollectionHidden = "tv.setCollectionHidden"
    static let liveTVHomeRows = "tv.homeRows"
    static let liveTVSaveHomeRows = "tv.saveHomeRows"

    static let liveTV: Set<String> = [
        liveTVState, liveTVLineup, liveTVOnNow, liveTVGuide, liveTVProgram, liveTVWatch,
        liveTVSetFavorite, liveTVSetCollectionHidden, liveTVHomeRows, liveTVSaveHomeRows
    ]
}
