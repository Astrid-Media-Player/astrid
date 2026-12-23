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
nonisolated struct DownloadItemFacts: Equatable, Sendable {
    let title: String
    let subtitle: String?
    let kind: String
    let seriesID: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
}

/// One creation request from the bridge, already validated from the loaded
/// title model.
nonisolated struct DownloadCreateCommand: Equatable, Sendable {
    let contentID: String
    let episodeID: String?
    let mediaFileID: String?
    let quality: String
    let series: Bool
    let seasonNumber: Int?
    let facts: DownloadItemFacts
}

@MainActor
final class DownloadManager {
    let serverURL: String
    let profileID: String
    let store: OfflineDownloadStore
    let service: any DownloadService
    let fileTransfer: any DownloadFileTransferring
    let modelContext: ModelContext
    let scope: @MainActor () async -> ProfileScope?
    let capability: @MainActor () async -> DownloadPolicy?
    let sleep: @Sendable (Duration) async throws -> Void

    /// Called after local state changes (records, progress, subscriptions,
    /// sync status). The session controller forwards it to the frontend.
    var onChange: (() -> Void)?

    var records: [OfflineDownloadRecord] = []
    var subscriptions: [DownloadSubscriptionRecord] = []
    var isSyncing = false
    var lastError: String?
    var pendingProgressCount = 0
    var isRetired = false

    // SwiftLint type body limit: the state machine lives in extensions.
    var transferTasks: [String: Task<Void, Never>] = [:]
    var syncTask: Task<Void, Never>?
    var progressTask: Task<Void, Never>?
    var preparingTask: Task<Void, Never>?
    var syncAgain = false
    var subscriptionSyncTask: Task<Void, Never>?
    var lastProgressNotify: [String: Date] = [:]
    var lastRecordRevision: [String: Int] = [:]

    init(
        serverURL: String,
        profileID: String,
        modelContext: ModelContext,
        scope: @escaping @MainActor () async -> ProfileScope?,
        capability: @escaping @MainActor () async -> DownloadPolicy?,
        service: any DownloadService,
        fileTransfer: any DownloadFileTransferring = DownloadFileClient(),
        store: OfflineDownloadStore = OfflineDownloadStore(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.serverURL = serverURL
        self.profileID = profileID
        self.modelContext = modelContext
        self.scope = scope
        self.capability = capability
        self.service = service
        self.fileTransfer = fileTransfer
        self.store = store
        self.sleep = sleep
        reloadLocal()
    }

    // MARK: - Local queries

    func reloadLocal() {
        let serverURL = serverURL
        let profileID = profileID
        do {
            records = try modelContext.fetch(FetchDescriptor<OfflineDownloadRecord>(
                predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID },
                sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
            subscriptions = try modelContext.fetch(FetchDescriptor<DownloadSubscriptionRecord>(
                predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID },
                sortBy: [SortDescriptor(\.seriesID, order: .forward)]))
            let progress = try modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
                predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))
            pendingProgressCount = progress.filter(\.pending).count
        } catch {
            lastError = L10n.string("Could not read the local download library.")
        }
    }

    func storedRecord(_ downloadID: String) -> OfflineDownloadRecord? {
        records.first { $0.downloadID == downloadID }
    }

    func totalLocalBytes() -> Int64 {
        records.reduce(Int64(0)) { $0 + $1.bytesDownloaded }
    }

    func profileBytes() -> Int64 {
        store.profileByteCount(serverURL: serverURL, profileID: profileID)
    }

    func notify() {
        guard !isRetired else { return }
        onChange?()
    }

    func saveContext() {
        do {
            try modelContext.save()
        } catch {
            lastError = L10n.string("Could not save the local download library.")
        }
    }

    /// Queues a local record after a server row arrived. Returns true when the
    /// record needs its media content (re)fetched because a new revision
    /// replaced it.
    @discardableResult
    func upsert(entry: DownloadEntry, facts: DownloadItemFacts?) -> OfflineDownloadRecord {
        if let existing = storedRecord(entry.id) {
            if entry.revision > existing.revision {
                cancelTransfer(existing.downloadID)
                store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: entry.id)
                existing.bytesDownloaded = 0
                existing.mediaFileName = nil
                existing.hasManifest = false
                existing.manifestVersion = 0
                existing.hasReportedCompletion = false
                existing.errorMessage = nil
                existing.phase = .waiting
            }
            existing.apply(entry)
            if let facts {
                if !facts.title.isEmpty { existing.title = facts.title }
                existing.subtitle = facts.subtitle ?? existing.subtitle
                existing.kind = facts.kind
                if let seriesID = facts.seriesID { existing.seriesID = seriesID }
                if let season = facts.seasonNumber { existing.seasonNumber = season }
                if let episode = facts.episodeNumber { existing.episodeNumber = episode }
            }
            if let episodeID = entry.episodeID { existing.episodeID = episodeID }
            existing.updatedAt = Date()
            return existing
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
        reloadLocal()
        syncSubscriptionsIfNeeded()
        sync()
        flushOfflineProgress()
    }

    func retire() {
        guard !isRetired else { return }
        isRetired = true
        syncTask?.cancel()
        syncTask = nil
        preparingTask?.cancel()
        preparingTask = nil
        subscriptionSyncTask?.cancel()
        subscriptionSyncTask = nil
        progressTask?.cancel()
        progressTask = nil
        for task in transferTasks.values { task.cancel() }
        transferTasks.removeAll()
        onChange = nil
    }
}
