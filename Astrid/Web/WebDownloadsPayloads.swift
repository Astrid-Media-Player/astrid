//
//  WebDownloadsPayloads.swift
//  Astrid
//
//  The downloads wire shapes, in lockstep with the matching payload types in
//  Frontend/src/bridge/types.ts. They carry decisions already made by
//  `DownloadPolicy`; the frontend only draws them.
//

import Foundation

/// A quality preset with its label facts, camelCase on the bridge.
nonisolated struct WebDownloadQuality: Codable, Equatable, Sendable {
    let preset: String
    let bitrateKbps: Int?
    let maxHeight: Int?

    init(_ option: DownloadQualityOption) {
        preset = option.preset
        bitrateKbps = option.bitrateKbps
        maxHeight = option.maxHeight
    }
}

/// `downloads.capability` and the `downloads.capabilityChanged` event: whether
/// the acting profile may download, and what the server offers it.
///
/// - `available`: downloads are enabled on the server and allowed for this
///   profile.
/// - `disabled`: the server answered no. `reason` says whose decision it was.
/// - `unavailable`: there is no usable answer. `reason` is `unsupported`,
///   `error` or `unknown` (not read yet).
nonisolated struct WebDownloadsCapabilityState: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.capability.v2"

    let schema: String
    let availability: String
    let reason: DownloadRefusal?
    /// The presets the profile may request, in the server's order. Empty
    /// unless downloads are available.
    var qualities: [WebDownloadQuality] = []
    /// A single title can be created and its bytes fetched.
    var canDownload = false
    /// Seasons and whole series can be downloaded.
    var canDownloadSeasons = false
    var canMonitorSeries = false
    /// Why the capability request failed, when it did.
    var failure: WebLoadFailure?

    init(_ state: DownloadCapabilityModel.State) {
        schema = Self.schemaVersion
        switch state {
        case .known(let policy):
            reason = policy.refusal
            switch policy.refusal {
            case nil: availability = "available"
            case .serverDisabled, .accountNotAllowed: availability = "disabled"
            default: availability = "unavailable"
            }
            qualities = policy.profileQualities.map(WebDownloadQuality.init)
            canDownload = policy.canTransfer
            canDownloadSeasons = policy.canBatch
            canMonitorSeries = policy.canMonitorSeries
        case .unknown:
            availability = "unavailable"
            reason = .unknown
        case .unsupported:
            availability = "unavailable"
            reason = .unsupported
        case .failed(let loadFailure):
            availability = "unavailable"
            reason = .error
            failure = WebLoadFailure(loadFailure)
        }
    }
}

/// One quality preset in order, including whether the target may request it.
nonisolated struct WebDownloadQualityChoice: Codable, Equatable, Sendable {
    let preset: String
    let bitrateKbps: Int?
    let maxHeight: Int?
    let available: Bool
    let reason: DownloadQualityUnavailableReason?

    init(_ offer: DownloadQualityOffer) {
        preset = offer.quality.preset
        bitrateKbps = offer.quality.bitrateKbps
        maxHeight = offer.quality.maxHeight
        available = offer.isAvailable
        reason = offer.unavailableReason
    }
}

/// `downloads.eligibility`: whether one title, episode or season can be offered
/// for download. An offer, not a permission: Silo authorises the request.
nonisolated struct WebDownloadEligibility: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.eligibility.v1"

    let schema: String
    let itemID: String
    let episodeID: String?
    let seasonNumber: Int?
    let eligible: Bool
    let reason: DownloadRefusal?
    let qualities: [WebDownloadQuality]
    /// Every server preset in order, including disabled ones and their reasons.
    let qualityChoices: [WebDownloadQualityChoice]
    /// The profile's playback quality ceiling for these choices, when known.
    let playbackCeiling: Int?
    /// The title's highest readable source height, when known.
    let maxSourceHeight: Int?
    /// The request may name a specific version (`media_file_id`).
    let acceptsVersion: Bool
    /// The profile may create single-title downloads.
    let canDownload: Bool
    /// The profile may create season and series batches.
    let canDownloadSeasons: Bool
    /// The profile may keep series episodes downloaded with a monitor.
    let canMonitorSeries: Bool
    /// Subscription modes this server accepts, in the capability's order.
    let monitoringModes: [String]
    /// The quality presets the profile may request, in server order.
    let availableQualities: [WebDownloadQuality]

    init(
        itemID: String, episodeID: String?, seasonNumber: Int?, eligibility: DownloadEligibility,
        canDownload: Bool, canDownloadSeasons: Bool, canMonitorSeries: Bool,
        monitoringModes: [String], availableQualities: [DownloadQualityOption]
    ) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.episodeID = episodeID
        self.seasonNumber = seasonNumber
        eligible = eligibility.isEligible
        reason = eligibility.refusal
        qualities = eligibility.qualities.map(WebDownloadQuality.init)
        qualityChoices = eligibility.qualityOffers.map(WebDownloadQualityChoice.init)
        playbackCeiling = eligibility.playbackCeiling
        maxSourceHeight = eligibility.maxSourceHeight
        acceptsVersion = eligibility.acceptsVersion
        self.canDownload = canDownload
        self.canDownloadSeasons = canDownloadSeasons
        self.canMonitorSeries = canMonitorSeries
        self.monitoringModes = monitoringModes
        self.availableQualities = availableQualities.map(WebDownloadQuality.init)
    }
}

/// Progress of an explicit quality replacement on one local download. The
/// original copy stays playable while this runs.
nonisolated struct WebDownloadReplacement: Codable, Equatable, Sendable {
    let quality: String
    let state: String
    let bytesDownloaded: Int64
    let totalBytes: Int64
    let progress: Double?
    let preparationState: String?
    let preparationQueuePosition: Int?
    let preparationProgress: Double?
    let preparationRemainingSeconds: Int?
    let errorMessage: String?

    init?(_ record: OfflineDownloadRecord, _ replacement: DownloadReplacementRecord, waitReason: String? = nil) {
        let phase = replacement.phase
        let snapshot = replacement.snapshot
        quality = replacement.quality
        state = phase.rawValue
        let total = snapshot?.fileSize ?? record.fileSize
        totalBytes = total
        let written = max(0, replacement.bytesDownloaded)
        bytesDownloaded = phase == .downloading ? written : 0
        switch phase {
        case .preparing:
            progress = snapshot?.preparationProgress.map { min(1, max(0, $0)) }
        case .downloading:
            progress = total > 0 ? min(1, max(0, Double(written) / Double(total))) : nil
        case .failed, .cancelled:
            progress = nil
        }
        preparationState = snapshot?.preparationState
        preparationQueuePosition = snapshot?.preparationQueuePosition
        preparationProgress = snapshot?.preparationProgress
        preparationRemainingSeconds = snapshot?.preparationRemainingSeconds
        errorMessage = waitReason ?? replacement.errorMessage
    }
}

/// One local download row on the library page.
nonisolated struct WebDownloadRecord: Codable, Equatable, Sendable {
    let downloadID: String
    let contentID: String
    let episodeID: String?
    let batchID: String?
    let title: String
    let subtitle: String?
    let kind: String
    let seriesID: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let quality: String
    let effectiveQuality: String
    let deliveryFormat: String
    let serverStatus: String
    let phase: String
    let fileSize: Int64
    let bytesDownloaded: Int64
    let durationSeconds: Double?
    let createdAt: String
    let updatedAt: String
    let completedAt: String?
    let errorMessage: String?
    let isPlayable: Bool
    let pendingDelete: Bool
    let retrying: Bool
    /// Smoothed transfer rate while downloading, in bytes per second.
    let bytesPerSecond: Int64?
    /// Estimated seconds until the remaining bytes are complete, when known.
    let estimatedSecondsRemaining: Int?
    let preparationState: String?
    let preparationQueuePosition: Int?
    let preparationProgress: Double?
    let preparationRemainingSeconds: Int?
    /// One-based position among waiting rows, when this row is queued.
    let queuePosition: Int?
    /// Active or failed/cancelled explicit quality replacement, when present.
    let replacement: WebDownloadReplacement?
    let episodeGroupLabel: String?

    init(
        _ record: OfflineDownloadRecord, retrying: Bool = false,
        metrics: DownloadTransferMetrics? = nil, queuePosition: Int? = nil,
        replacement: DownloadReplacementRecord? = nil, waitReason: String? = nil,
        episodeGroup: SeasonSummary? = nil
    ) {
        downloadID = record.downloadID
        contentID = record.contentID
        episodeID = record.episodeID
        batchID = record.batchID
        title = record.title
        subtitle = record.subtitle
        kind = record.kind
        seriesID = record.seriesID
        seasonNumber = record.seasonNumber
        episodeGroupLabel = episodeGroup?.label ?? EpisodeGroupNaming.label(number: record.seasonNumber)
        episodeNumber = record.episodeNumber
        quality = record.quality
        effectiveQuality = record.effectiveQuality
        deliveryFormat = record.deliveryFormat
        serverStatus = record.serverStatus
        phase = record.phase.rawValue
        fileSize = record.fileSize
        bytesDownloaded = record.bytesDownloaded
        durationSeconds = record.durationSeconds > 0 ? record.durationSeconds : nil
        createdAt = record.createdAt
        updatedAt = DownloadManager.timestamp(record.updatedAt)
        completedAt = record.completedAt
        errorMessage = phase == "waiting" ? waitReason ?? record.errorMessage : record.errorMessage
        isPlayable = record.isPlayable
        pendingDelete = record.pendingDelete
        self.retrying = retrying
        if record.phase == .downloading, let metrics, metrics.bytesPerSecond > 0 {
            bytesPerSecond = Int64(metrics.bytesPerSecond.rounded())
            if let remaining = metrics.estimatedSecondsRemaining, remaining > 0 {
                estimatedSecondsRemaining = Int(remaining.rounded(.up))
            } else if record.fileSize > record.bytesDownloaded {
                estimatedSecondsRemaining = Int(
                    (Double(record.fileSize - record.bytesDownloaded) / metrics.bytesPerSecond)
                        .rounded(.up))
            } else {
                estimatedSecondsRemaining = nil
            }
        } else {
            bytesPerSecond = nil
            estimatedSecondsRemaining = nil
        }
        preparationState = record.preparationState
        preparationQueuePosition = record.preparationQueuePosition
        preparationProgress = record.preparationProgress
        preparationRemainingSeconds = record.preparationRemainingSeconds
        self.queuePosition = queuePosition
        self.replacement = replacement.flatMap { WebDownloadReplacement(record, $0, waitReason: waitReason) }
    }
}

/// One mirrored series monitor.
nonisolated struct WebDownloadSubscription: Codable, Equatable, Sendable {
    let subscriptionID: String
    let seriesID: String
    let seriesTitle: String?
    let mode: String
    let seasonNumbers: [Int]
    let targetSeason: Int?
    let deleteWatched: Bool
    let maxStorageBytes: Int64
    let quality: String
    let active: Bool

    init(_ record: DownloadSubscriptionRecord) {
        subscriptionID = record.subscriptionID
        seriesID = record.seriesID
        seriesTitle = record.seriesTitle
        mode = record.mode
        seasonNumbers = record.seasonNumbers
        targetSeason = record.targetSeason
        deleteWatched = record.deleteWatched
        maxStorageBytes = record.maxStorageBytes
        quality = record.quality
        active = record.active
    }
}

/// `downloads.library` and `downloads.libraryChanged`: the acting profile's
/// local download library, monitors and storage totals.
nonisolated struct WebDownloadsLibraryState: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.library.v1"

    let schema: String
    struct PendingRegistration: Codable, Equatable, Sendable {
        let id: String
        let title: String
        let message: String
    }

    let pendingRegistrations: [PendingRegistration]
    let entries: [WebDownloadRecord]
    let subscriptions: [WebDownloadSubscription]
    let totalBytes: Int64
    let profileBytes: Int64
    /// Free space on the download volume, when the filesystem reports it.
    let availableDiskBytes: Int64?
    /// Folder that currently holds the managed downloads.
    let downloadDirectory: String?
    /// Whether the chosen folder is the built-in Application Support default.
    let downloadDirectoryIsDefault: Bool
    /// Whether the chosen download folder is currently reachable and writable.
    let storageAvailable: Bool
    /// User-facing explanation when the chosen folder is unavailable.
    let storageIssue: String?
    /// Progress of an in-flight folder migration, when one is running or just ended.
    let migration: WebDownloadDirectoryMigration?
    let pendingProgressCount: Int
    let isSyncing: Bool
    let error: String?
    /// Transfers wait because the network is a hotspot or in Low Data Mode.
    let isHeldForNetwork: Bool

    @MainActor
    init(
        _ manager: DownloadManager, downloadDirectory: String? = nil,
        downloadDirectoryIsDefault: Bool? = nil,
        migration: WebDownloadDirectoryMigration? = nil
    ) {
        schema = Self.schemaVersion
        pendingRegistrations = manager.waits.values.sorted { $0.retryAt < $1.retryAt }.compactMap { wait in
            guard let title = wait.operation?.title else { return nil }
            return PendingRegistration(id: wait.key, title: title, message: wait.reason)
        }
        let positions = manager.queuePositions()
        entries = manager.records.map { record in
            let group = record.seriesID.flatMap { seriesID in
                record.seasonNumber.flatMap { manager.episodeGroups[seriesID]?[$0] }
            }
            return WebDownloadRecord(
                record, retrying: manager.isRetrying(record.downloadID),
                metrics: manager.transferMetrics(for: record.downloadID),
                queuePosition: positions[record.downloadID],
                replacement: manager.replacementRecords[record.downloadID],
                waitReason: manager.waits[record.downloadID]?.reason, episodeGroup: group)
        }
        subscriptions = manager.subscriptions.map(WebDownloadSubscription.init)
        totalBytes = manager.totalLocalBytes()
        profileBytes = manager.profileBytes()
        availableDiskBytes = manager.reportedDiskBytes()
        self.downloadDirectory = downloadDirectory
        self.downloadDirectoryIsDefault = downloadDirectoryIsDefault
            ?? (manager.store.root.standardizedFileURL.path
                == OfflineDownloadStore.defaultRoot.standardizedFileURL.path)
        storageAvailable = manager.isStorageAvailable
        storageIssue = manager.storageIssue
        self.migration = migration
        pendingProgressCount = manager.pendingProgressCount
        isSyncing = manager.isSyncing
        error = manager.lastError
        isHeldForNetwork = manager.isHeldForNetwork
    }
}

/// `downloads.qualityOptions`: the authoritative preset choices for changing
/// one existing download's quality, including disabled choices and reasons.
nonisolated struct WebDownloadQualityOptions: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.qualityOptions.v1"

    let schema: String
    let downloadID: String
    let currentQuality: WebDownloadQuality
    let currentEffectiveQuality: String?
    let runtimeSeconds: Double?
    let qualityChoices: [WebDownloadQualityChoice]
    let playbackCeiling: Int?
    let maxSourceHeight: Int?
    let canChange: Bool
}

/// `downloads.qualityOutcome`: emitted when an explicit replacement finishes,
/// fails or is cancelled. The original download is preserved on failure.
nonisolated struct WebDownloadQualityOutcome: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.qualityOutcome.v1"

    let schema: String
    let downloadID: String
    let title: String
    let outcome: String
    let quality: String
    let qualityBitrateKbps: Int?
    let qualityMaxHeight: Int?
    let errorMessage: String?
}

/// The answer to `downloads.create`.
nonisolated struct WebDownloadCreateResult: Codable, Equatable, Sendable {
    let created: Int
    let skipped: Int
    var queued = false
}

/// The latest state of a folder migration shown in Settings.
nonisolated struct WebDownloadDirectoryMigration: Codable, Equatable, Sendable {
    let state: String
    let progress: Double
    let copiedBytes: Int64
    let totalBytes: Int64
    let error: String?
}

/// The result of the native folder picker. Nothing changes until the chooser
/// confirms a move or the location is applied with no existing downloads.
nonisolated struct WebDownloadDirectoryChoice: Codable, Equatable, Sendable {
    let cancelled: Bool
    let path: String?
    let existingDownloadCount: Int
    let existingBytes: Int64
    /// True when the choice is Astrid's built-in Application Support folder.
    let isDefault: Bool
}

/// `downloads.artwork`: a cached local image as a data URL, so the hosted
/// frontend can draw download artwork without a network request.
nonisolated struct WebDownloadArtwork: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.artwork.v1"

    let schema: String
    let mimeType: String
    let dataURL: String

    init(data: Data, mimeType: String) {
        schema = Self.schemaVersion
        self.mimeType = mimeType
        dataURL = "data:\(mimeType);base64,\(data.base64EncodedString())"
    }
}
