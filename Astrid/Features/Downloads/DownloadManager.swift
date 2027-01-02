//
//  DownloadManager.swift
//  Astrid
//
//  The one owner of managed offline downloads for the acting server profile:
//  registry reconciliation, creation, transfers, revocation, local files,
//  series monitors and offline progress. SwiftUI/React never call Silo's
//  download routes; they read this model and send it identifiers.
//

import Foundation
import SwiftData

/// What the title page knows about the item being downloaded, before its
/// manifest arrives.
nonisolated struct DownloadItemFacts: Codable, Equatable, Sendable {
    let title: String
    let subtitle: String?
    let kind: String
    let seriesID: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
}

/// One creation request from the bridge, already validated from the loaded
/// title model. Batch requests carry the loaded model's per-episode facts so
/// every queued row has its own title and numbering before its manifest exists.
nonisolated struct DownloadCreateCommand: Codable, Equatable, Sendable {
    let contentID: String
    let episodeID: String?
    let mediaFileID: String?
    let quality: String
    let series: Bool
    let seasonNumber: Int?
    let facts: DownloadItemFacts
    let episodeFacts: [String: DownloadItemFacts]

    init(
        contentID: String, episodeID: String?, mediaFileID: String?, quality: String,
        series: Bool, seasonNumber: Int?, facts: DownloadItemFacts,
        episodeFacts: [String: DownloadItemFacts] = [:]
    ) {
        self.contentID = contentID
        self.episodeID = episodeID
        self.mediaFileID = mediaFileID
        self.quality = quality
        self.series = series
        self.seasonNumber = seasonNumber
        self.facts = facts
        self.episodeFacts = episodeFacts
    }
}

/// Resolves episode metadata outside a title-page creation (for example a
/// monitor row discovered by registry sync). The loaded title model is
/// consulted first; a catalog item read may fill a row whose title page is not
/// open. Nil leaves the row untouched for its manifest to describe.
typealias DownloadEpisodeFactsResolver = @MainActor (String, String) async -> DownloadItemFacts?

@MainActor
final class DownloadManager {
    let serverURL: String
    let profileID: String
    /// Addresses this server had before, whose folders may still hold files.
    let previousServerURLs: [String]
    private(set) var store: OfflineDownloadStore
    let service: any DownloadService
    let fileTransfer: any DownloadFileTransferring
    let modelContext: ModelContext
    let scope: @MainActor () async -> ProfileScope?
    let capability: @MainActor () async -> DownloadPolicy?
    /// Whether the acting server is currently believed reachable. Downloads
    /// keep their local library and queued progress intact without issuing
    /// registry, transfer or sync requests while offline.
    var serverAvailable: @MainActor () -> Bool = { true }
    /// Group names read for this manager's acting server and profile.
    var episodeGroups: [String: [Int: SeasonSummary]] = [:]
    let sleep: @Sendable (Duration) async throws -> Void
    let autoRetry: Bool
    let maxConcurrentTransfers: Int
    let availableDiskBytesProvider: (@MainActor () -> Int64?)?
    let episodeFactsResolver: DownloadEpisodeFactsResolver?
    var transferMetrics: [String: DownloadTransferMetrics] = [:]
    var progressSavedAt: [String: Date] = [:]
    var lastProgressFlushAt: Date = .distantPast
    var progressSaveTask: Task<Void, Never>?
    var queuePriorities: [String: Int] = [:]
    var pendingCreateKeys: Set<String> = []
    /// Test seam for runtime write-failure coverage. Production saves through
    /// the model context exactly as before.
    var saveHandler: @MainActor (ModelContext) throws -> Void = { try $0.save() }

    /// Called after local state changes (records, progress, subscriptions,
    /// sync status). The session controller forwards it to the frontend.
    var onChange: (() -> Void)?

    var records: [OfflineDownloadRecord] = []
    var subscriptions: [DownloadSubscriptionRecord] = []
    var isSyncing = false
    var lastError: String?
    var isStorageAvailable = true
    var storageIssue: String?
    var mediaVerificationStamps: [String: MediaFileStamp] = [:]
    var replacementTasks: [String: Task<Void, Never>] = [:]
    var replacementRecords: [String: DownloadReplacementRecord] = [:]
    var pendingQualityChangeIDs: Set<String> = []
    var onQualityOutcome: ((WebDownloadQualityOutcome) -> Void)?
    var pendingProgressCount = 0
    var isRetired = false
    /// The library is being copied to another folder; its files must not change.
    var isMovingStorage: Bool
    var didCleanReplacements = false

    // SwiftLint type body limit: the state machine lives in extensions.
    var transferTasks: [String: Task<Void, Never>] = [:] {
        didSet { activity.update(isTransferring: !transferTasks.isEmpty) }
    }
    let activity = DownloadActivity()
    /// The network is limited, so transfers wait for another one.
    private(set) var isHeldForNetwork = false
    var outcomes = DownloadOutcomes()
    /// Called when no transfer is left running, with how the last ones ended.
    var onSettled: ((DownloadOutcomes) -> Void)?
    var syncTask: Task<Void, Never>?
    var progressTask: Task<Void, Never>?
    var preparingTask: Task<Void, Never>?
    var syncAgain = false
    var awaitingRegistryRefresh = false
    var subscriptionSyncTask: Task<Void, Never>?
    /// When transfer progress was last saved and reported. Shared by every
    /// transfer, because a report carries the state of them all.
    var lastProgressNotify = Date.distantPast
    /// The last free space measured for a report (`reportedDiskBytes`).
    var freeSpace: (bytes: Int64?, readAt: Date) = (nil, .distantPast)
    var freeSpaceTask: Task<Void, Never>?
    /// Measured sizes of finished downloads (`profileBytes`).
    var settledBytes: [String: (updatedAt: Date, bytes: Int64)] = [:]
    var lastRecordRevision: [String: Int] = [:]
    var waits: [String: DownloadWaitRecord] = [:]
    var waitTasks: [String: Task<Void, Never>] = [:]
    var retryTasks: [String: Task<Void, Never>] = [:]
    var retryAttempts: [String: Int] = [:]

    init(
        serverURL: String,
        profileID: String,
        modelContext: ModelContext,
        scope: @escaping @MainActor () async -> ProfileScope?,
        capability: @escaping @MainActor () async -> DownloadPolicy?,
        service: any DownloadService,
        fileTransfer: any DownloadFileTransferring = DownloadFileClient(),
        store: OfflineDownloadStore = OfflineDownloadStore(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        autoRetry: Bool = true,
        maxConcurrentTransfers: Int = 2,
        availableDiskBytesProvider: (@MainActor () -> Int64?)? = nil,
        episodeFactsResolver: DownloadEpisodeFactsResolver? = nil,
        isMovingStorage: Bool = false,
        previousServerURLs: [String] = []
    ) {
        self.previousServerURLs = previousServerURLs
        self.isMovingStorage = isMovingStorage
        modelContext.autosaveEnabled = false
        self.serverURL = serverURL
        self.profileID = profileID
        self.modelContext = modelContext
        self.scope = scope
        self.capability = capability
        self.service = service
        self.fileTransfer = fileTransfer
        self.store = store
        self.sleep = sleep
        self.autoRetry = autoRetry
        self.maxConcurrentTransfers = max(1, maxConcurrentTransfers)
        self.availableDiskBytesProvider = availableDiskBytesProvider
        self.episodeFactsResolver = episodeFactsResolver
        store.excludeFromBackups(serverURL: serverURL, profileID: profileID)
        reloadLocal()
    }

    /// One consistent episode subtitle line across creation, queued rows and
    /// manifests: series title followed by the S# E# numbering.
    nonisolated static func episodeSubtitleLine(
        seriesTitle: String?, seasonNumber: Int?, episodeNumber: Int?
    ) -> String? {
        var parts: [String] = []
        if let seriesTitle {
            let trimmed = seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append(trimmed) }
        }
        if let seasonNumber, let episodeNumber {
            parts.append("S\(seasonNumber) E\(episodeNumber)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A server-generated season label is never an episode title. It can be
    /// useful as a season card heading, but not as the title of an episode row.
    nonisolated static func isSeasonLabel(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["season ", "series "] where trimmed.hasPrefix(prefix) {
            let suffix = trimmed.dropFirst(prefix.count)
            return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
        }
        return false
    }

    nonisolated static func fallbackEpisodeTitle() -> String {
        L10n.string("Episode")
    }

    /// The series name carried by an older episode subtitle, when still present.
    nonisolated static func seriesTitle(fromSubtitle subtitle: String?) -> String? {
        guard let subtitle else { return nil }
        let parts = subtitle.components(separatedBy: " · ")
        guard parts.count >= 2 else { return nil }
        let last = parts[parts.count - 1].trimmingCharacters(in: .whitespacesAndNewlines)
        let numbering = last.split(separator: " ")
        guard numbering.count == 2, numbering[0].hasPrefix("S"), numbering[1].hasPrefix("E") else {
            return nil
        }
        guard Int(numbering[0].dropFirst()) != nil, Int(numbering[1].dropFirst()) != nil else {
            return nil
        }
        let series = parts.dropLast().joined(separator: " · ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return series.isEmpty ? nil : series
    }

    // MARK: - Local queries

    func hasLocalMediaFile(_ record: OfflineDownloadRecord) -> Bool {
        guard let fileName = record.mediaFileName else { return false }
        let url = store.mediaURL(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
            fileName: fileName)
        return FileManager.default.fileExists(atPath: url.path)
    }

    func storedRecord(_ downloadID: String) -> OfflineDownloadRecord? {
        records.first { $0.downloadID == downloadID }
    }

    func totalLocalBytes() -> Int64 {
        records.reduce(Int64(0)) { $0 + $1.bytesDownloaded }
    }

    /// Bytes on disk for the profile's downloads. Every progress report asks
    /// for this, so a finished download is measured once and then only again
    /// after its row changes or the library is reloaded.
    func profileBytes() -> Int64 {
        records.reduce(Int64(0)) { total, record in
            let id = record.downloadID
            let isSettled = record.isPlayable && replacementRecords[id] == nil
            if isSettled, let known = settledBytes[id], known.updatedAt == record.updatedAt {
                return total + known.bytes
            }
            let bytes = store.downloadByteCount(serverURL: serverURL, profileID: profileID, downloadID: id)
            settledBytes[id] = isSettled ? (record.updatedAt, bytes) : nil
            return total + bytes
        }
    }

    /// Asks macOS, which can take tens of milliseconds. Reports use
    /// `reportedDiskBytes` instead.
    func availableDiskBytes() -> Int64? {
        availableDiskBytesProvider?() ?? store.availableCapacityBytes()
    }

    /// Switches the local library to a migrated root without changing any
    /// persisted record: every reference is derived from the store root.
    func updateStoreRoot(_ root: URL) {
        store = OfflineDownloadStore(root: root)
        store.excludeFromBackups(serverURL: serverURL, profileID: profileID)
        freeSpaceTask?.cancel()
        freeSpaceTask = nil
        freeSpace = (nil, .distantPast)
        mediaVerificationStamps.removeAll()
        didCleanReplacements = false
        reloadLocal()
        notify()
    }

    func setHeldForNetwork(_ isHeld: Bool) {
        guard isHeld != isHeldForNetwork, !isRetired else { return }
        isHeldForNetwork = isHeld
        if isHeld { returnTransfersToQueue() } else { resumeAfterHold() }
        notify()
    }

    /// True while a transfer, preparation poll or retry could write files.
    /// Folder migration is refused until these settle so files cannot move
    /// out from under an active write.
    var hasActiveDownloadWork: Bool {
        if !waits.isEmpty || !transferTasks.isEmpty || !replacementTasks.isEmpty { return true }
        if replacementRecords.values.contains(where: { $0.phase.isActive }) { return true }
        return records.contains { record in
            guard !record.isPlayable, !record.pendingDelete else { return false }
            return record.phase == .waiting || record.phase == .preparing
                || record.phase == .downloading || isRetrying(record.downloadID)
        }
    }

    func notify() {
        guard !isRetired else { return }
        onChange?()
    }

    func isRetrying(_ downloadID: String) -> Bool {
        retryTasks[downloadID] != nil
    }

    /// The local media file for a ready download, when it exists on disk.
    func localMediaURL(downloadID: String) -> URL? {
        guard let record = storedRecord(downloadID), record.isPlayable,
              hasLocalMediaFile(record), let fileName = record.mediaFileName else { return nil }
        return store.mediaURL(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID, fileName: fileName)
    }

    /// Cached artwork bytes and their image MIME type for one download.
    func artwork(downloadID: String, kind: String) -> (data: Data, mimeType: String)? {
        guard ["poster", "backdrop", "logo", "series_poster"].contains(kind),
              let data = store.readAsset(
                kind: kind, serverURL: serverURL, profileID: profileID, downloadID: downloadID) else {
            return nil
        }
        return (data, Self.imageMimeType(data))
    }

    nonisolated static func imageMimeType(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return "image/jpeg"
        }
        if bytes.count >= 8, Array(bytes.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return "image/png"
        }
        if bytes.count >= 12, Array(bytes.prefix(4)) == Array("RIFF".utf8),
           Array(bytes[8..<12]) == Array("WEBP".utf8) {
            return "image/webp"
        }
        if bytes.count >= 6, String(bytes: bytes.prefix(4), encoding: .ascii) == "GIF8" {
            return "image/gif"
        }
        return "image/jpeg"
    }

    /// Queues a local record after a server row arrived. Returns true when the
    /// record needs its media content (re)fetched because a new revision
    /// replaced it.
    @discardableResult
    func upsert(entry: DownloadEntry, facts: DownloadItemFacts?) -> OfflineDownloadRecord {
        if let existing = storedRecord(entry.id) {
            return updateExistingRecord(existing, entry: entry, facts: facts)
        }
        let created = OfflineDownloadRecord(
            serverURL: serverURL, profileID: profileID, entry: entry,
            title: facts?.title ?? entry.contentID,
            subtitle: facts?.subtitle,
            kind: facts?.kind ?? (entry.episodeID == nil ? "movie" : "episode"),
            seriesID: facts?.seriesID,
            seasonNumber: facts?.seasonNumber,
            episodeNumber: facts?.episodeNumber)
        modelContext.insert(created)
        records.append(created)
        return created
    }

    /// The device decode capabilities sent on creation, so Silo can choose a
    /// playable original or prepare a compatibility artifact.
    func deviceCaps() -> DownloadDeviceCaps {
        let decoder = DecodeCapabilities.measure()
        return DownloadDeviceCaps(
            codecsVideo: decoder.videoCodecs,
            codecsAudio: decoder.audioCodecs,
            audioPassthroughCodecs: nil,
            containers: decoder.containers,
            maxResolution: "2160p",
            hdr: false)
    }

    // MARK: - Lifecycle

    /// Refreshes everything when the profile's Home opens, returns to the
    /// foreground, reconnects or receives a download event.
    func refreshAll() {
        guard !isRetired else { return }
        refreshRegistry()
        syncSubscriptionsIfNeeded()
        flushOfflineProgress()
    }

    func retire() {
        guard !isRetired else { return }
        for task in replacementTasks.values { task.cancel() }
        replacementTasks.removeAll()
        saveContext()
        isRetired = true
        syncTask?.cancel()
        syncTask = nil
        preparingTask?.cancel()
        preparingTask = nil
        subscriptionSyncTask?.cancel()
        subscriptionSyncTask = nil
        progressTask?.cancel()
        progressTask = nil
        freeSpaceTask?.cancel()
        freeSpaceTask = nil
        progressSaveTask?.cancel()
        progressSaveTask = nil
        for task in transferTasks.values { task.cancel() }
        transferTasks.removeAll()
        for task in waitTasks.values { task.cancel() }
        waitTasks.removeAll()
        for task in retryTasks.values { task.cancel() }
        retryTasks.removeAll()
        retryAttempts.removeAll()
        transferMetrics.removeAll()
        onChange = nil
    }
}
