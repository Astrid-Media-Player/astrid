//
//  ServerActivity.swift
//  Astrid
//

import Foundation

/// Who is watching what, from `getAdminPlaybackSummary`.
///
/// The summary is the admin surface built for this question: a live count and
/// a bounded sample of the sessions behind it, without paging and without the
/// detail a full session row carries. That is why it is the heartbeat's read
/// rather than the session list.
///
/// Every live session is listed — including the administrator's own playback
/// and playback on other profiles of their account — as Silo's web activity
/// indicator lists every session it observes.
nonisolated struct PlaybackSummary: Equatable, Sendable {
    /// Every live playback observation on the server (`count`), even when the
    /// `items` sample is capped.
    let count: Int
    let sessions: [PlaybackSession]

    /// How many streams are live on the server.
    var watching: Int { max(count, sessions.count) }
}

/// Only the fields needed by the activity list are decoded.
nonisolated struct AdminPlaybackSessionsPage: Decodable, Sendable {
    let items: [PlaybackSession]
}

/// One live playback session from the summary or detailed list.
nonisolated struct PlaybackSession: Identifiable, Equatable, Sendable {
    let id: String
    let userID: String
    var itemID: String? = nil
    /// Card-size poster of the title (an episode's series poster) as a path
    /// on the server: present on detailed rows, absent on summary rows.
    var posterURL: String?
    /// The episode or item title, as the server names it.
    let mediaTitle: String
    let mediaType: String
    /// For an episode, the series it belongs to.
    let seriesTitle: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let isPaused: Bool

    /// What a row shows under the person: the series and numbering for an
    /// episode, the item's own kind otherwise.
    var detail: String {
        if let seriesTitle, !seriesTitle.isEmpty {
            var parts = [seriesTitle]
            if let seasonNumber, let episodeNumber { parts.append("S\(seasonNumber) E\(episodeNumber)") }
            return parts.joined(separator: " · ")
        }
        return mediaType.isEmpty ? mediaTitle : mediaType.capitalized
    }
}

extension PlaybackSummary: Decodable {
    private enum CodingKeys: String, CodingKey {
        case count
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        count = try container.decodeIfPresent(Int.self, forKey: .count) ?? 0
        sessions = try container.decodeIfPresent([PlaybackSession].self, forKey: .items) ?? []
    }
}

extension PlaybackSession: Decodable {
    private enum CodingKeys: String, CodingKey {
        case itemID = "media_item_id"
        case posterURL = "poster_url"
        case userID = "user_id"
        case mediaTitle = "media_title"
        case mediaType = "media_type"
        case seriesTitle = "series_title"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case isPaused = "is_paused"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The summary item names no session id, so a stable identity is built
        // from what identifies the row to a person: the viewer and what they
        // are watching.
        let userID = try container.decodeIfPresent(String.self, forKey: .userID) ?? ""
        let title = try container.decodeIfPresent(String.self, forKey: .mediaTitle) ?? ""
        self.userID = userID
        if let value = try container.decodeIfPresent(String.self, forKey: .itemID),
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            itemID = value
        }
        if let value = try container.decodeIfPresent(String.self, forKey: .posterURL),
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            posterURL = value
        }
        mediaTitle = title
        id = "\(userID)-\(title)"
        mediaType = try container.decodeIfPresent(String.self, forKey: .mediaType) ?? ""
        seriesTitle = try container.decodeIfPresent(String.self, forKey: .seriesTitle)
        seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
        episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber)
        isPaused = try container.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
    }
}
