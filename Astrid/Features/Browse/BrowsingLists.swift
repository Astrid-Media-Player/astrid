//
//  BrowsingLists.swift
//  Astrid
//

import Foundation

/// `PageInfo`: the cursor for the next page, absent on the last.
nonisolated struct CursorPage: Decodable, Equatable, Sendable {
    let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case nextCursor = "next_cursor"
    }
}

/// A grid page's items and how to ask for more.
///
/// For You, the watchlist and history all page the same way — a list of cards
/// and a cursor — so one model and one view serve all three. What differs is
/// only which read fills them.
nonisolated struct BrowsePage: Equatable, Sendable {
    let items: [CatalogCard]
    /// Cursor for the next page; absent on the last one.
    let nextCursor: String?

}

extension BrowsePage: Decodable {
    private enum CodingKeys: String, CodingKey {
        case items
        case page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([CatalogCard].self, forKey: .items) ?? []
        nextCursor = try container.decodeIfPresent(CursorPage.self, forKey: .page)?.nextCursor
    }
}

/// "For you": a single recommendation row, whose cards are the same catalog
/// items a row on Home shows.
///
/// The contract answers a row rather than a paged list, so it is its own shape,
/// even though the grid that draws it is the same.
nonisolated struct ForYouRow: Decodable, Sendable {
    let title: String
    let items: [CatalogCard]

    init(title: String, items: [CatalogCard]) {
        self.title = title
        self.items = items
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        items = try container.decodeIfPresent([CatalogCard].self, forKey: .items) ?? []
    }
}

/// One entry of the watch history: the title, and the last time it was watched.
nonisolated struct HistoryEntry: Identifiable, Equatable, Sendable {
    let card: CatalogCard
    /// The most recent watch of this item.
    let watch: WatchRecord

    var id: String { card.id }
}

/// `HistoryWatch`: when the item was last watched, and whether it finished.
nonisolated struct WatchRecord: Equatable, Sendable {
    /// The episode or file actually played, which may not be the card's own
    /// item.
    let mediaItemID: String

    init(mediaItemID: String, watchedAt: Date?, durationSeconds: Double, completed: Bool) {
        self.mediaItemID = mediaItemID
        self.watchedAt = watchedAt
        self.durationSeconds = durationSeconds
        self.completed = completed
    }
    /// RFC 3339, with milliseconds.
    let watchedAt: Date?
    let durationSeconds: Double
    let completed: Bool

    /// Whether the watch finished. The contract's `completed`, and nothing
    /// invented from duration: a history row does not say how far it got.
    var status: String {
        completed ? L10n.string("Watched") : L10n.string("Partly watched")
    }

    /// When: a short date, or nothing if the server sent one Astrid cannot read.
    var whenLabel: String? {
        guard let watchedAt else { return nil }
        return L10nFormat.date(watchedAt)
    }
}

extension HistoryEntry: Decodable {
    private enum CodingKeys: String, CodingKey {
        case watch
    }

    /// A history row carries the card's own members plus `watch`, so it decodes
    /// as a card from the same object, with one member read alongside it.
    init(from decoder: any Decoder) throws {
        card = try CatalogCard(from: decoder)
        watch = try decoder.container(keyedBy: CodingKeys.self).decode(WatchRecord.self, forKey: .watch)
    }
}

extension WatchRecord: Decodable {
    private enum CodingKeys: String, CodingKey {
        case mediaItemID = "media_item_id"
        case watchedAt = "watched_at"
        case durationSeconds = "duration_seconds"
        case completed
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mediaItemID = try container.decodeIfPresent(String.self, forKey: .mediaItemID) ?? ""
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        completed = try container.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        watchedAt = (try container.decodeIfPresent(String.self, forKey: .watchedAt)).flatMap(Self.instant)
    }

    /// The contract sends RFC 3339 with millisecond precision.
    private static func instant(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

/// The health collection, for history.
nonisolated struct HistoryPage: Equatable, Sendable {
    let entries: [HistoryEntry]
    let nextCursor: String?

}

extension HistoryPage: Decodable {
    private enum CodingKeys: String, CodingKey {
        case items
        case page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decodeIfPresent([HistoryEntry].self, forKey: .items) ?? []
        nextCursor = try container.decodeIfPresent(CursorPage.self, forKey: .page)?.nextCursor
    }
}
