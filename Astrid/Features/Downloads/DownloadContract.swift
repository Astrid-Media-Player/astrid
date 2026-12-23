//
//  DownloadContract.swift
//  Astrid
//
//  The managed downloads wire contract from Silo Server (`docs/downloads-api.md`
//  and `contracts/api/v2/openapi.json`, checked at fd27a07). Astrid always sends
//  `X-Silo-Device-Id`, so every row it creates is a managed device entry.
//

import Foundation

/// One managed download row (`DownloadEntry`).
nonisolated struct DownloadEntry: Decodable, Equatable, Sendable {
    let id: String
    let contentID: String
    let episodeID: String?
    let batchID: String?
    let deviceID: String?
    let mediaFileID: String?
    let fileSize: Int64
    let bytesSent: Int64
    let kind: String?
    let status: String
    let quality: String
    let effectiveQuality: String
    let deliveryFormat: String
    let targetBitrateKbps: Int
    let revision: Int
    let createdAt: String
    let completedAt: String?
    let statusEventAt: String?
    let preparation: DownloadPreparation?

    private enum CodingKeys: String, CodingKey {
        case id, status, quality, revision, preparation
        case contentID = "content_id"
        case episodeID = "episode_id"
        case batchID = "batch_id"
        case deviceID = "device_id"
        case mediaFileID = "media_file_id"
        case fileSize = "file_size"
        case bytesSent = "bytes_sent"
        case kind
        case effectiveQuality = "effective_quality"
        case deliveryFormat = "delivery_format"
        case targetBitrateKbps = "target_bitrate_kbps"
        case createdAt = "created_at"
        case completedAt = "completed_at"
        case statusEventAt = "status_event_at"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        contentID = try container.decode(String.self, forKey: .contentID)
        episodeID = try container.decodeIfPresent(String.self, forKey: .episodeID)
        batchID = try container.decodeIfPresent(String.self, forKey: .batchID)
        deviceID = try container.decodeIfPresent(String.self, forKey: .deviceID)
        mediaFileID = try container.decodeIfPresent(String.self, forKey: .mediaFileID)
        fileSize = try container.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        bytesSent = try container.decodeIfPresent(Int64.self, forKey: .bytesSent) ?? 0
        kind = try container.decodeIfPresent(String.self, forKey: .kind)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        quality = try container.decodeIfPresent(String.self, forKey: .quality) ?? "original"
        effectiveQuality = try container.decodeIfPresent(String.self, forKey: .effectiveQuality) ?? quality
        deliveryFormat = try container.decodeIfPresent(String.self, forKey: .deliveryFormat) ?? "original"
        targetBitrateKbps = try container.decodeIfPresent(Int.self, forKey: .targetBitrateKbps) ?? 0
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        completedAt = try container.decodeIfPresent(String.self, forKey: .completedAt)
        statusEventAt = try container.decodeIfPresent(String.self, forKey: .statusEventAt)
        preparation = try container.decodeIfPresent(DownloadPreparation.self, forKey: .preparation)
    }

    init(
        id: String, contentID: String, episodeID: String? = nil, batchID: String? = nil,
        deviceID: String? = nil, mediaFileID: String? = "42", fileSize: Int64 = 0,
        bytesSent: Int64 = 0, kind: String? = "queued", status: String,
        quality: String = "original", effectiveQuality: String? = nil,
        deliveryFormat: String = "original", targetBitrateKbps: Int = 0,
        revision: Int = 1, createdAt: String = "2026-01-01T00:00:00.000Z",
        completedAt: String? = nil, statusEventAt: String? = nil,
        preparation: DownloadPreparation? = nil
    ) {
        self.id = id
        self.contentID = contentID
        self.episodeID = episodeID
        self.batchID = batchID
        self.deviceID = deviceID
        self.mediaFileID = mediaFileID
        self.fileSize = fileSize
        self.bytesSent = bytesSent
        self.kind = kind
        self.status = status
        self.quality = quality
        self.effectiveQuality = effectiveQuality ?? quality
        self.deliveryFormat = deliveryFormat
        self.targetBitrateKbps = targetBitrateKbps
        self.revision = revision
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.statusEventAt = statusEventAt
        self.preparation = preparation
    }
}

/// A preparing row's queue position or encode progress (`DownloadPreparation`).
nonisolated struct DownloadPreparation: Decodable, Equatable, Sendable {
    let state: String
    let queuePosition: Int?
    let progress: Double?
    let remainingSeconds: Int?

    private enum CodingKeys: String, CodingKey {
        case state, progress
        case queuePosition = "queue_position"
        case remainingSeconds = "remaining_seconds"
    }
}

/// A list page's cursor state (`PageInfo`).
nonisolated struct DownloadPageInfo: Decodable, Equatable, Sendable {
    let hasMore: Bool
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case hasMore = "has_more"
        case nextCursor = "next_cursor"
    }
}

/// `listDownloads` (`GET /api/v2/downloads`).
nonisolated struct DownloadListResponse: Decodable, Equatable, Sendable {
    let items: [DownloadEntry]
    let page: DownloadPageInfo
}

/// One skipped episode in a batch creation or batch manifest page.
nonisolated struct DownloadSkipped: Decodable, Equatable, Sendable {
    let episodeID: String?
    let downloadID: String?
    let reason: String?

    private enum CodingKeys: String, CodingKey {
        case reason
        case episodeID = "episode_id"
        case downloadID = "download_id"
    }
}

/// `createDownloads` (`POST /api/v2/downloads`) answers 202 with one page.
nonisolated struct DownloadCreateResponse: Decodable, Equatable, Sendable {
    let items: [DownloadEntry]
    let skipped: [DownloadSkipped]
    let page: DownloadPageInfo
    let batchID: String?

    private enum CodingKeys: String, CodingKey {
        case items, skipped, page
        case batchID = "batch_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([DownloadEntry].self, forKey: .items) ?? []
        skipped = try container.decodeIfPresent([DownloadSkipped].self, forKey: .skipped) ?? []
        page = try container.decodeIfPresent(DownloadPageInfo.self, forKey: .page)
            ?? DownloadPageInfo(hasMore: false, nextCursor: nil)
        batchID = try container.decodeIfPresent(String.self, forKey: .batchID)
    }

    init(
        items: [DownloadEntry], skipped: [DownloadSkipped] = [],
        page: DownloadPageInfo = DownloadPageInfo(hasMore: false, nextCursor: nil),
        batchID: String? = nil
    ) {
        self.items = items
        self.skipped = skipped
        self.page = page
        self.batchID = batchID
    }
}

/// Device decode capabilities sent on creation (`DownloadCreateBody.caps`).
nonisolated struct DownloadDeviceCaps: Encodable, Equatable, Sendable {
    let codecsVideo: [String]
    let codecsAudio: [String]
    let audioPassthroughCodecs: [String]?
    let containers: [String]
    let maxResolution: String
    let hdr: Bool

    private enum CodingKeys: String, CodingKey {
        case codecsVideo = "codecs_video"
        case codecsAudio = "codecs_audio"
        case audioPassthroughCodecs = "audio_passthrough_codecs"
        case containers
        case maxResolution = "max_resolution"
        case hdr
    }
}

/// `createDownloads` body (`DownloadCreateBody`). Absent fields are omitted:
/// `season_number`'s presence is what selects one season.
nonisolated struct DownloadCreateRequest: Encodable, Equatable, Sendable {
    let contentID: String
    let episodeID: String?
    let mediaFileID: String?
    let quality: String?
    let series: Bool?
    let seasonNumber: Int?
    let batchID: String?
    let expectedRevision: Int?
    let expectedDownloadID: String?
    let caps: DownloadDeviceCaps?

    private enum CodingKeys: String, CodingKey {
        case contentID = "content_id"
        case episodeID = "episode_id"
        case mediaFileID = "media_file_id"
        case quality, series
        case seasonNumber = "season_number"
        case batchID = "batch_id"
        case expectedRevision = "expected_revision"
        case expectedDownloadID = "expected_download_id"
        case caps
    }
}

/// `reportDownloadStatus` body: a revision-bound local status event.
nonisolated struct DownloadStatusReport: Encodable, Equatable, Sendable {
    let status: String
    let updatedAt: String
    let revision: Int

    private enum CodingKeys: String, CodingKey {
        case status, revision
        case updatedAt = "updated_at"
    }
}
