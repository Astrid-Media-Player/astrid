//
//  PlaybackEpisodeActivity.swift
//  Astrid
//

import Foundation

/// One entry of `listProgress` (`GET /api/v2/progress`): the profile's watch
/// progress for one item, with when it last changed.
///
/// The server lists entries newest change first. The title page uses the
/// recency of incomplete episodes to resume the most recently watched one
/// when several are incomplete; the status and position are the server's, not
/// inferred locally.
nonisolated struct ProgressEntry: Decodable, Equatable, Sendable {
    let mediaItemID: String
    let positionSeconds: Double
    let durationSeconds: Double
    let completed: Bool
    let updatedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case mediaItemID = "media_item_id"
        case positionSeconds = "position_seconds"
        case durationSeconds = "duration_seconds"
        case completed
        case updatedAt = "updated_at"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mediaItemID = try container.decode(String.self, forKey: .mediaItemID)
        positionSeconds = try container.decodeIfPresent(Double.self, forKey: .positionSeconds) ?? 0
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        completed = try container.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        let raw = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        updatedAt = raw.flatMap(Self.instant)
    }

    /// The contract sends RFC 3339 with millisecond precision.
    private static func instant(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

/// The `page` cursor state of a cursor-paged collection (`PageInfo`).
nonisolated struct CursorPageInfo: Decodable, Equatable, Sendable {
    let hasMore: Bool
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case hasMore = "has_more"
        case nextCursor = "next_cursor"
    }
}

/// The `listProgress` envelope: a cursor page of progress entries.
nonisolated struct ProgressCollection: Decodable, Equatable, Sendable {
    let items: [ProgressEntry]
    let hasMore: Bool
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case items
        case page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([ProgressEntry].self, forKey: .items) ?? []
        let page = try container.decodeIfPresent(CursorPageInfo.self, forKey: .page)
        hasMore = page?.hasMore ?? false
        nextCursor = page?.nextCursor
    }
}

/// The recency of the profile's incomplete episodes and films, by catalog id:
/// `updated_at` from `listProgress`. Absent when the read failed or the item
/// has no incomplete progress, so the resolver falls back to canonical order.
nonisolated struct PlaybackActivity: Equatable, Sendable {
    let updatedAt: [String: Date]

    /// No activity known: the resolver orders incomplete episodes canonically.
    static let unknown = PlaybackActivity(updatedAt: [:])

    /// When the profile last changed its progress for the item, if known.
    func lastActivity(for itemID: String) -> Date? {
        updatedAt[itemID]
    }
}

/// Reads the profile's progress for ranking incomplete episodes. Documented
/// as `listProgress`.
nonisolated protocol PlaybackActivityReading: Sendable {
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity
}

extension HomeClient: PlaybackActivityReading {
    /// One page of `listProgress` filtered to `status=in_progress`, newest
    /// change first: enough to rank a series' incomplete episodes without
    /// paging a large history. A failed or empty read is "no activity known".
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity {
        var components = URLComponents(
            url: TitleRequestURL.progress(baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "status", value: "in_progress"),
            URLQueryItem(name: "limit", value: "200")
        ]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: ProgressCollection.self)
        var updated: [String: Date] = [:]
        for entry in page.items {
            guard let date = entry.updatedAt, !entry.completed else { continue }
            if let existing = updated[entry.mediaItemID], existing >= date { continue }
            updated[entry.mediaItemID] = date
        }
        return PlaybackActivity(updatedAt: updated)
    }
}
