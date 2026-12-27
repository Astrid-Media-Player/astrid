//
//  OfflineDownload.swift
//  Astrid
//
//  Local state for Silo's managed downloads: one row per device download, the
//  queued offline progress events, and the device's series monitors. Media,
//  manifests and assets live as files under Application Support; SwiftData
//  holds the state that makes them findable and reconcilable.
//

import Foundation
import SwiftData

/// Where a local download is in its own lifecycle. The server's row status is
/// kept separately (`serverStatus`): an administrator can revoke or fail a row
/// while the local copy is still playable.
nonisolated enum OfflineDownloadPhase: String, Codable, Sendable {
    /// Created or registered, waiting for the server artifact or a transfer slot.
    case waiting
    /// The server is preparing a remux or transcode artifact.
    case preparing
    /// Bytes are being written to the local partial file.
    case downloading
    /// The viewer paused the transfer; partial bytes stay on disk.
    case paused
    /// The media bytes, manifest and assets are durably stored and playable.
    case ready
    /// The server asked the device to remove its copy (administrator revoke).
    case revoked
    /// The last attempt failed; the error is in `errorMessage`.
    case failed
    /// The completed local file disappeared from available storage. Metadata
    /// is kept for an explicit re-download or removal, but sync must never
    /// revive it into a transfer on its own.
    case missing
    /// The server row is no longer listed; the local files remain playable.
    case orphaned
}

/// State of an explicit quality replacement. The original local copy stays
/// intact until the replacement is downloaded and verified; failed/cancelled
/// states persist as a revision guard so sync never clobbers the original copy.
nonisolated enum DownloadReplacementPhase: String, Codable, Sendable {
    case preparing
    case downloading
    case failed
    case cancelled

    var isActive: Bool { self == .preparing || self == .downloading }
    var isTerminal: Bool { self == .failed || self == .cancelled }
}

/// Server entry metadata for the replacement revision. Kept apart from the
/// original record so the original local metadata and playback remain valid
/// until the swap succeeds.
nonisolated struct DownloadReplacementSnapshot: Codable, Equatable, Sendable {
    var revision: Int
    var quality: String
    var effectiveQuality: String
    var deliveryFormat: String
    var targetBitrateKbps: Int
    var fileSize: Int64
    var status: String
    var completedAt: String?
    var preparationState: String?
    var preparationQueuePosition: Int?
    var preparationProgress: Double?
    var preparationRemainingSeconds: Int?
    var qualityBitrateKbps: Int?
    var qualityMaxHeight: Int?

    init(entry: DownloadEntry, quality: DownloadQualityOption?) {
        revision = entry.revision
        self.quality = entry.quality
        effectiveQuality = entry.effectiveQuality
        deliveryFormat = entry.deliveryFormat
        targetBitrateKbps = entry.targetBitrateKbps
        fileSize = entry.fileSize
        status = entry.status
        completedAt = entry.completedAt
        preparationState = entry.preparation?.state
        preparationQueuePosition = entry.preparation?.queuePosition
        preparationProgress = entry.preparation?.progress
        preparationRemainingSeconds = entry.preparation?.remainingSeconds
        qualityBitrateKbps = quality?.bitrateKbps
        qualityMaxHeight = quality?.maxHeight
    }

    mutating func update(from entry: DownloadEntry) {
        revision = max(revision, entry.revision)
        if !entry.quality.isEmpty { quality = entry.quality }
        if !entry.effectiveQuality.isEmpty { effectiveQuality = entry.effectiveQuality }
        if !entry.deliveryFormat.isEmpty { deliveryFormat = entry.deliveryFormat }
        targetBitrateKbps = entry.targetBitrateKbps
        if entry.fileSize > 0 { fileSize = entry.fileSize }
        status = entry.status
        if let completedAt = entry.completedAt { self.completedAt = completedAt }
        preparationState = entry.preparation?.state
        preparationQueuePosition = entry.preparation?.queuePosition
        preparationProgress = entry.preparation?.progress
        preparationRemainingSeconds = entry.preparation?.remainingSeconds
    }
}

enum AstridSchemaV8OfflineDownloadRecord {
    @Model
    final class OfflineDownloadRecord {
        #Unique<OfflineDownloadRecord>([\.serverURL, \.profileID, \.downloadID])
        var serverURL: String
        var profileID: String
        var downloadID: String
        var contentID: String
        var episodeID: String?
        var batchID: String?
        var title: String
        var subtitle: String?
        var kind: String
        var seriesID: String?
        var seasonNumber: Int?
        var episodeNumber: Int?
        var quality: String
        var effectiveQuality: String
        var deliveryFormat: String
        var targetBitrateKbps: Int
        var revision: Int
        var serverStatus: String
        var phaseRaw: String
        var fileSize: Int64
        var bytesDownloaded: Int64
        var createdAt: String
        var completedAt: String?
        var updatedAt: Date
        var mediaFileName: String?
        var errorMessage: String?
        var preparationState: String?
        var preparationQueuePosition: Int?
        var preparationProgress: Double?
        var preparationRemainingSeconds: Int?
        var manifestVersion: Int
        var hasManifest: Bool
        var durationSeconds: Double
        /// The server accepted a `completed` status report for the current local
        /// copy. False while a finished local file still needs to report it.
        var hasReportedCompletion: Bool
        /// Queued server deletion: the local copy is gone, the server row still has
        /// to be deleted when reachable (or the revoked entry confirmed).
        var pendingDelete: Bool

        var phase: OfflineDownloadPhase {
            get { OfflineDownloadPhase(rawValue: phaseRaw) ?? .waiting }
            set { phaseRaw = newValue.rawValue }
        }

        var isPlayable: Bool {
            (phase == .ready || phase == .orphaned) && mediaFileName != nil && hasManifest
        }

        init(
            serverURL: String, profileID: String, entry: DownloadEntry,
            title: String, subtitle: String?, kind: String,
            seriesID: String?, seasonNumber: Int?, episodeNumber: Int?,
            phase: OfflineDownloadPhase = .waiting
        ) {
            self.serverURL = serverURL
            self.profileID = profileID
            downloadID = entry.id
            contentID = entry.contentID
            episodeID = entry.episodeID
            batchID = entry.batchID
            self.title = title
            self.subtitle = subtitle
            self.kind = kind
            self.seriesID = seriesID
            self.seasonNumber = seasonNumber
            self.episodeNumber = episodeNumber
            quality = entry.quality
            effectiveQuality = entry.effectiveQuality
            deliveryFormat = entry.deliveryFormat
            targetBitrateKbps = entry.targetBitrateKbps
            revision = entry.revision
            serverStatus = entry.status
            phaseRaw = phase.rawValue
            fileSize = entry.fileSize
            bytesDownloaded = 0
            createdAt = entry.createdAt
            completedAt = entry.completedAt
            updatedAt = Date()
            mediaFileName = nil
            errorMessage = nil
            preparationState = entry.preparation?.state
            preparationQueuePosition = entry.preparation?.queuePosition
            preparationProgress = entry.preparation?.progress
            preparationRemainingSeconds = entry.preparation?.remainingSeconds
            manifestVersion = 0
            hasManifest = false
            durationSeconds = 0
            hasReportedCompletion = false
            pendingDelete = false
        }

        func apply(_ entry: DownloadEntry) {
            contentID = entry.contentID
            if let episodeID = entry.episodeID { self.episodeID = episodeID }
            if let batchID = entry.batchID { self.batchID = batchID }
            quality = entry.quality
            effectiveQuality = entry.effectiveQuality
            deliveryFormat = entry.deliveryFormat
            targetBitrateKbps = entry.targetBitrateKbps
            revision = entry.revision
            serverStatus = entry.status
            fileSize = entry.fileSize
            createdAt = entry.createdAt
            completedAt = entry.completedAt
            updatedAt = Date()
            preparationState = entry.preparation?.state
            preparationQueuePosition = entry.preparation?.queuePosition
            preparationProgress = entry.preparation?.progress
            preparationRemainingSeconds = entry.preparation?.remainingSeconds
            if entry.status == "completed" { hasReportedCompletion = true }
        }
    }
    }

typealias OfflineDownloadRecord = AstridSchemaV8OfflineDownloadRecord.OfflineDownloadRecord

/// Persisted quality replacement state for one download. Kept apart from the
/// original download record so the original metadata and local file remain
/// authoritative and playable until the replacement is verified.
enum AstridSchemaV8DownloadReplacementRecord {
    @Model
    final class DownloadReplacementRecord {
        #Unique<DownloadReplacementRecord>([\.serverURL, \.profileID, \.downloadID])
        var serverURL: String
        var profileID: String
        var downloadID: String
        var quality: String
        var stateRaw: String
        var errorMessage: String?
        var stagingID: String?
        var snapshotData: Data?
        var bytesDownloaded: Int64
        var updatedAt: Date

        var phase: DownloadReplacementPhase {
            get { DownloadReplacementPhase(rawValue: stateRaw) ?? .failed }
            set { stateRaw = newValue.rawValue }
        }

        var snapshot: DownloadReplacementSnapshot? {
            get {
                guard let data = snapshotData else { return nil }
                return try? JSONDecoder().decode(DownloadReplacementSnapshot.self, from: data)
            }
            set { snapshotData = newValue.flatMap { try? JSONEncoder().encode($0) } }
        }

        init(
            serverURL: String, profileID: String, downloadID: String, quality: String,
            phase: DownloadReplacementPhase, snapshot: DownloadReplacementSnapshot
        ) {
            self.serverURL = serverURL
            self.profileID = profileID
            self.downloadID = downloadID
            self.quality = quality
            stateRaw = phase.rawValue
            errorMessage = nil
            stagingID = nil
            snapshotData = try? JSONEncoder().encode(snapshot)
            bytesDownloaded = 0
            updatedAt = Date()
        }
    }
    }

typealias DownloadReplacementRecord = AstridSchemaV8DownloadReplacementRecord.DownloadReplacementRecord

/// Persisted queue ordering for one download. Kept as its own model so the
/// V5 download schema remains unchanged and the V6 migration adds only this
/// table. Lower `priority` starts first; absent rows preserve creation order.
enum AstridSchemaV8QueuePriorityRecord {
    @Model
    final class DownloadQueuePriorityRecord {
        #Unique<DownloadQueuePriorityRecord>([\.serverURL, \.profileID, \.downloadID])
        var serverURL: String
        var profileID: String
        var downloadID: String
        var priority: Int

        init(serverURL: String, profileID: String, downloadID: String, priority: Int) {
            self.serverURL = serverURL
            self.profileID = profileID
            self.downloadID = downloadID
            self.priority = priority
        }
    }
    }

typealias DownloadQueuePriorityRecord = AstridSchemaV8QueuePriorityRecord.DownloadQueuePriorityRecord

/// One queued offline progress write (`OfflineProgressEvent` in the Silo
/// client guide). Coalesced per item: the newest profile event wins.
enum AstridSchemaV8OfflineProgressRecord {
    @Model
    final class OfflineProgressRecord {
        #Unique<OfflineProgressRecord>([\.serverURL, \.profileID, \.mediaItemID])
        var serverURL: String
        var profileID: String
        var mediaItemID: String
        var positionMs: Int
        var durationMs: Int
        var updatedAt: String
        var queuedAt: Date
        /// Still waiting to be flushed to the server. A synced row is kept as the
        /// local resume position for offline playback.
        var pending: Bool

        init(serverURL: String, profileID: String, mediaItemID: String, positionMs: Int, durationMs: Int, updatedAt: String) {
            self.serverURL = serverURL
            self.profileID = profileID
            self.mediaItemID = mediaItemID
            self.positionMs = positionMs
            self.durationMs = durationMs
            self.updatedAt = updatedAt
            queuedAt = Date()
            pending = true
        }
    }
    }

/// V10 adds the overtaken event, so replaying a title before Silo is reachable
/// cannot discard an earlier finish.
enum AstridSchemaV10OfflineProgressRecord {
    @Model
    final class OfflineProgressRecord {
        #Unique<OfflineProgressRecord>([\.serverURL, \.profileID, \.mediaItemID])
        var serverURL: String
        var profileID: String
        var mediaItemID: String
        var positionMs: Int
        var durationMs: Int
        var updatedAt: String
        var queuedAt: Date
        /// Still waiting to be flushed to the server. A synced row is kept as the
        /// local resume position for offline playback.
        var pending: Bool
        /// The furthest unsent event that a newer, earlier position replaced. It
        /// keeps its own time and is sent before the current position.
        var overtakenPositionMs: Int?
        var overtakenDurationMs: Int?
        var overtakenUpdatedAt: String?

        init(serverURL: String, profileID: String, mediaItemID: String, positionMs: Int, durationMs: Int, updatedAt: String) {
            self.serverURL = serverURL
            self.profileID = profileID
            self.mediaItemID = mediaItemID
            self.positionMs = positionMs
            self.durationMs = durationMs
            self.updatedAt = updatedAt
            queuedAt = Date()
            pending = true
        }
    }
}

typealias OfflineProgressRecord = AstridSchemaV10OfflineProgressRecord.OfflineProgressRecord

/// A device-scoped series monitor, mirrored locally so the Downloads page can
/// show and edit it while the server is unreachable.
enum AstridSchemaV8DownloadSubscriptionRecord {
    @Model
    final class DownloadSubscriptionRecord {
        #Unique<DownloadSubscriptionRecord>([\.serverURL, \.profileID, \.subscriptionID])
        var serverURL: String
        var profileID: String
        var subscriptionID: String
        var seriesID: String
        var seriesTitle: String?
        var mode: String
        var seasonNumbersData: Data
        var targetSeason: Int?
        var deleteWatched: Bool
        var maxStorageBytes: Int64
        var quality: String
        var active: Bool
        var createdAt: String
        var updatedAt: String
        var etag: String

        var seasonNumbers: [Int] {
            get { (try? JSONDecoder().decode([Int].self, from: seasonNumbersData)) ?? [] }
            set { seasonNumbersData = (try? JSONEncoder().encode(newValue)) ?? Data() }
        }

        init(serverURL: String, profileID: String, subscription: DownloadSubscription) {
            self.serverURL = serverURL
            self.profileID = profileID
            subscriptionID = subscription.id
            seriesID = subscription.seriesID
            seriesTitle = nil
            mode = subscription.mode
            seasonNumbersData = (try? JSONEncoder().encode(subscription.seasonNumbers)) ?? Data()
            targetSeason = subscription.targetSeason
            deleteWatched = subscription.deleteWatched
            maxStorageBytes = subscription.maxStorageBytes
            quality = subscription.quality
            active = subscription.active
            createdAt = subscription.createdAt
            updatedAt = subscription.updatedAt
            etag = subscription.etag
        }

        func apply(_ subscription: DownloadSubscription) {
            seriesID = subscription.seriesID
            mode = subscription.mode
            seasonNumbers = subscription.seasonNumbers
            targetSeason = subscription.targetSeason
            deleteWatched = subscription.deleteWatched
            maxStorageBytes = subscription.maxStorageBytes
            quality = subscription.quality
            active = subscription.active
            createdAt = subscription.createdAt
            updatedAt = subscription.updatedAt
            etag = subscription.etag
        }
    }
    }

typealias DownloadSubscriptionRecord = AstridSchemaV8DownloadSubscriptionRecord.DownloadSubscriptionRecord
