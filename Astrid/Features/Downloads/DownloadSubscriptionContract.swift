//
//  DownloadSubscriptionContract.swift
//  Astrid
//
//  Series monitor and offline progress reconciliation wire shapes.
//

import Foundation

// MARK: - Series monitoring

nonisolated struct DownloadSubscription: Decodable, Equatable, Sendable {
    let id: String
    let seriesID: String
    let mode: String
    let seasonNumbers: [Int]
    let targetSeason: Int?
    let deleteWatched: Bool
    let maxStorageBytes: Int64
    let quality: String
    let active: Bool
    let createdAt: String
    let updatedAt: String
    let etag: String

    private enum CodingKeys: String, CodingKey {
        case id, mode, quality, active, etag
        case seriesID = "series_id"
        case seasonNumbers = "season_numbers"
        case targetSeason = "target_season"
        case deleteWatched = "delete_watched"
        case maxStorageBytes = "max_storage_bytes"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

nonisolated struct DownloadSubscriptionList: Decodable, Equatable, Sendable {
    let items: [DownloadSubscription]
    let page: DownloadPageInfo
}

nonisolated struct DownloadSubscriptionCreate: Encodable, Equatable, Sendable {
    let seriesID: String
    let mode: String
    let seasonNumbers: [Int]?
    let deleteWatched: Bool
    let maxStorageBytes: Int64
    let quality: String?

    private enum CodingKeys: String, CodingKey {
        case mode, quality
        case seriesID = "series_id"
        case seasonNumbers = "season_numbers"
        case deleteWatched = "delete_watched"
        case maxStorageBytes = "max_storage_bytes"
    }
}

nonisolated struct DownloadSubscriptionPatch: Encodable, Equatable, Sendable {
    var mode: String?
    var seasonNumbers: [Int]?
    var deleteWatched: Bool?
    var maxStorageBytes: Int64?
    var quality: String?
    var active: Bool?

    private enum CodingKeys: String, CodingKey {
        case mode, quality, active
        case seasonNumbers = "season_numbers"
        case deleteWatched = "delete_watched"
        case maxStorageBytes = "max_storage_bytes"
    }
}

nonisolated struct DownloadSubscriptionSyncBody: Encodable, Equatable, Sendable {
    let subscriptionID: String
    let etag: String

    private enum CodingKeys: String, CodingKey {
        case etag
        case subscriptionID = "subscription_id"
    }
}

nonisolated struct DownloadSubscriptionSyncResponse: Decodable, Equatable, Sendable {
    let subscriptionID: String
    let registered: Int
    let examined: Int
    let page: DownloadPageInfo

    private enum CodingKeys: String, CodingKey {
        case registered, examined, page
        case subscriptionID = "subscription_id"
    }
}

// MARK: - Offline progress

nonisolated struct DownloadProgressSyncItem: Encodable, Hashable, Sendable {
    let mediaItemID: String
    let positionMs: Int
    let durationMs: Int
    let updatedAt: String

    private enum CodingKeys: String, CodingKey {
        case mediaItemID = "media_item_id"
        case positionMs = "position_ms"
        case durationMs = "duration_ms"
        case updatedAt = "updated_at"
    }
}

nonisolated struct DownloadProgressSyncBody: Encodable, Equatable, Sendable {
    let items: [DownloadProgressSyncItem]
}

/// The embedded failure in a sync result has no Problem Details instance.
nonisolated struct DownloadProgressSyncFailure: Decodable, Equatable, Sendable {
    let status: Int
    let detail: String
}

nonisolated struct DownloadProgressSyncResult: Decodable, Equatable, Sendable {
    let index: Int
    let mediaItemID: String
    let status: String
    let failure: DownloadProgressSyncFailure?

    init(index: Int, mediaItemID: String, status: String, failure: DownloadProgressSyncFailure? = nil) {
        self.index = index
        self.mediaItemID = mediaItemID
        self.status = status
        self.failure = failure
    }

    var resolvesQueuedEvent: Bool {
        switch status {
        case "success":
            failure == nil
        case "failure":
            failure?.status == 404 && failure?.detail == "Catalog item not found."
        default:
            false
        }
    }

    private enum CodingKeys: String, CodingKey {
        case index, status, failure
        case mediaItemID = "media_item_id"
    }
}

nonisolated struct DownloadProgressSyncResponse: Decodable, Equatable, Sendable {
    let items: [DownloadProgressSyncResult]
}
