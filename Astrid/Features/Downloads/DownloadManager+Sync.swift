//
//  DownloadManager+Sync.swift
//  Astrid
//
//  Registry reconciliation, preparing-row polling, revocation, subscription
//  sync and queued progress flush.
//

import Foundation
import SwiftData

/// A partial or incorrectly scoped listing cannot establish which rows disappeared.
struct IncompleteDownloadListing: Error {}

@MainActor
extension DownloadManager {
    /// A freed slot or a retry timer can also restart the queue while the
    /// registry is in flight. Hold those starts through the last refresh.
    func refreshRegistry() {
        awaitingRegistryRefresh = true
        sync()
        reloadLocal()
    }

    /// Starts a registry sync, coalescing a request that arrives while one is
    /// already running into one more pass.
    func sync() {
        guard !isRetired, !isMovingStorage, serverAvailable() else { return }
        if syncTask != nil {
            syncAgain = true
            return
        }
        syncTask = Task { [weak self] in await self?.runSync() }
    }

    private func runSync() async {
        repeat {
            syncAgain = false
            await performSync()
        } while syncAgain && !Task.isCancelled && !isRetired
        syncTask = nil
        isSyncing = false
        notify()
    }

    private func performSync() async {
        guard !isRetired else { return }
        isSyncing = true
        notify()
        guard let scope = await scope() else {
            lastError = L10n.string("Sign in again to update downloads.")
            return
        }
        let policy = await capability()
        do {
            // The listing speaks only for rows that existed when it was asked
            // for: a download created meanwhile is not missing from it, and one
            // deleted meanwhile must not come back.
            let known = Set(records.map(\.downloadID))
            let entries = try await registryEntries(scope: scope)
            let listed = Set(entries.map(\.id))
            guard await adopt(entries, known: known, policy: policy, scope: scope),
                  await reconcileAbsent(known.subtracting(listed), policy: policy, scope: scope) else {
                notify()
                return
            }
            recoverMergedMovies(listed: listed)
            lastError = nil
            guard saveContext() else {
                notify()
                return
            }
            if !syncAgain { awaitingRegistryRefresh = false }
            reloadLocal()
            startPendingTransfers()
            startPreparingPollIfNeeded()
        } catch {
            guard !Task.isCancelled else { return }
            lastError = Self.message(for: error, context: .registry)
        }
        notify()
    }

    /// Applies each listed row, saving before every server call that follows.
    /// Returns false when a save failed or the sync was cancelled.
    private func adopt(
        _ entries: [DownloadEntry], known: Set<String>, policy: DownloadPolicy?, scope: ProfileScope
    ) async -> Bool {
        for entry in entries {
            let facts = entry.status == "revoked" ? nil : await syncedEpisodeFacts(for: entry)
            guard !Task.isCancelled else { return false }
            if known.contains(entry.id), storedRecord(entry.id) == nil { continue }
            let record = upsert(entry: entry, facts: facts)
            guard saveContext() else { return false }
            await reconcile(record: record, entry: entry, policy: policy, scope: scope)
            guard saveContext() else { return false }
        }
        return !Task.isCancelled
    }

    /// Registry rows may arrive from a monitor or another client without a
    /// create command. Resolve episode metadata for rows that do not already
    /// carry it, so the library never falls back to a season label.
    private func syncedEpisodeFacts(for entry: DownloadEntry) async -> DownloadItemFacts? {
        guard let episodeID = entry.episodeID else { return nil }
        if let existing = storedRecord(entry.id),
           existing.episodeNumber != nil,
           !existing.title.isEmpty,
           !DownloadManager.isSeasonLabel(existing.title),
           existing.title != DownloadManager.seriesTitle(fromSubtitle: existing.subtitle) {
            return nil
        }
        return await episodeFactsResolver?(episodeID, entry.contentID)
    }

    /// Retry a transient reconnect failure once from page one. A later sync
    /// can still release the queue if this attempt fails too.
    private func registryEntries(scope: ProfileScope) async throws -> [DownloadEntry] {
        do {
            return try await allEntries(scope: scope)
        } catch where awaitingRegistryRefresh && Self.isTransient(error) && !syncAgain {
            try await sleep(.seconds(Self.retryDelay(attempt: 1)))
            try Task.checkCancellation()
            guard !syncAgain, serverAvailable() else { throw error }
            return try await allEntries(scope: scope)
        }
    }

    private func allEntries(scope: ProfileScope) async throws -> [DownloadEntry] {
        var entries: [DownloadEntry] = []
        var cursor: String?
        var seen = Set<String>()
        repeat {
            let page = try await service.listDownloads(scope: scope, cursor: cursor)
            guard page.items.allSatisfy({ $0.deviceID == nil || $0.deviceID == PlaybackDeviceIdentity.id }) else {
                throw IncompleteDownloadListing()
            }
            entries.append(contentsOf: page.items)
            guard page.page.hasMore else { break }
            // Rows absent from a listing are removed locally, so a listing that
            // stops early must fail rather than pass for a complete one.
            guard let next = page.page.nextCursor, !next.isEmpty, seen.insert(next).inserted else {
                throw IncompleteDownloadListing()
            }
            cursor = next
        } while cursor != nil
        return entries
    }

    func reconcile(
        record: OfflineDownloadRecord, entry: DownloadEntry, policy: DownloadPolicy?, scope: ProfileScope
    ) async {
        if record.pendingDelete {
            await finishQueuedDeletion(record, scope: scope)
            return
        }
        if entry.status == "revoked" {
            await handleRevoked(record, entry: entry, policy: policy, scope: scope)
            return
        }
        if replacementRecord(for: record) != nil {
            await reconcileReplacement(record, entry: entry, scope: scope)
            return
        }
        // A completed local file that disappeared stays missing until the
        // viewer explicitly downloads it again or removes the record. A sync
        // or server "ready" status must never revive it into a transfer.
        if record.phase == .missing {
            return
        }
        // A local ready copy stays playable unless a new revision replaced it;
        // upsert already reset the phase when that happened.
        if record.isPlayable {
            if record.phase == .orphaned { record.phase = .ready }
            if !record.hasReportedCompletion {
                _ = await reportStatus(record, status: "completed", scope: scope)
            }
            return
        }
        if record.phase == .paused {
            if entry.status == "failed" {
                record.phase = .failed
                record.errorMessage = L10n.string("The server couldn't prepare this download.")
            }
            return
        }
        applyRemoteStatus(entry.status, to: record)
    }

    private func applyRemoteStatus(_ status: String, to record: OfflineDownloadRecord) {
        guard record.phase != .missing else { return }
        switch status {
        case "preparing":
            record.phase = .preparing
            record.errorMessage = nil
        case "ready", "downloading", "completed", "queued":
            if transferTasks[record.downloadID] != nil, record.phase == .downloading { return }
            record.phase = .waiting
            record.errorMessage = nil
        case "failed":
            record.phase = .failed
            record.errorMessage = L10n.string("The server couldn't prepare this download.")
        default:
            break
        }
    }

    private func reconcileAbsent(
        _ absent: Set<String>, policy: DownloadPolicy?, scope: ProfileScope
    ) async -> Bool {
        for record in records where absent.contains(record.downloadID) {
            guard !Task.isCancelled else { return false }
            if record.pendingDelete {
                guard await finishQueuedDeletion(record, scope: scope) else { return false }
                continue
            }
            if record.isPlayable {
                // The server no longer lists it, but the local copy remains
                // playable; stop fetching for it.
                cancelTransfer(record.downloadID)
                if replacementRecord(for: record) != nil {
                    clearReplacementState(for: record, removeStaging: true)
                }
                record.phase = .orphaned
                guard saveContext() else { return false }
                continue
            }
            cancelTransfer(record.downloadID)
            if replacementRecord(for: record) != nil {
                clearReplacementState(for: record, removeStaging: true)
            }
            if removeLocalFiles(record.downloadID) {
                deleteRecord(record)
            } else {
                record.phase = .revoked
                record.pendingDelete = true
            }
            guard saveContext() else { return false }
        }
        return true
    }

    private func handleRevoked(
        _ record: OfflineDownloadRecord, entry: DownloadEntry, policy: DownloadPolicy?, scope: ProfileScope
    ) async {
        cancelTransfer(record.downloadID)
        if replacementRecord(for: record) != nil {
            clearReplacementState(for: record, removeStaging: true)
        }
        let removesLocal = policy?.capability.revokedRemovesLocal == true
        guard removesLocal else {
            if !record.isPlayable {
                record.phase = .revoked
                _ = saveContext()
            }
            return
        }
        let replacement = replacementRecords[record.downloadID]
        clearReplacementState(for: record, removeStaging: false)
        record.bytesDownloaded = 0
        record.mediaFileName = nil
        record.hasManifest = false
        record.manifestVersion = 0
        record.phase = .revoked
        record.errorMessage = nil
        record.pendingDelete = true
        guard saveContext() else { return }
        if let replacement {
            removeReplacementStaging(replacement)
        }
        _ = await finishQueuedDeletion(record, scope: scope)
    }

    @discardableResult
    func finishQueuedDeletion(_ record: OfflineDownloadRecord, scope: ProfileScope) async -> Bool {
        let isRemoved = removeDeletedDownloadArtifacts(record)
        do {
            try await service.deleteDownload(id: record.downloadID, scope: scope)
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            // Already gone from the server.
        } catch {
            // Stay queued; the next sync retries the confirmation.
            record.phase = .revoked
            return saveContext()
        }
        if isRemoved {
            deleteRecord(record)
        } else {
            // The files outlived the server entry, so the tombstone has to.
            record.phase = .revoked
        }
        return saveContext()
    }

    private func removeDeletedDownloadArtifacts(_ record: OfflineDownloadRecord) -> Bool {
        if let replacement = replacementRecords[record.downloadID] {
            removeReplacementStaging(replacement)
        }
        return removeLocalFiles(record.downloadID)
    }

    func deleteRecord(_ record: OfflineDownloadRecord) {
        setQueuePriority(nil, downloadID: record.downloadID)
        records.removeAll { $0.downloadID == record.downloadID }
        modelContext.delete(record)
    }

    func startPreparingPollIfNeeded() {
        guard !isRetired, serverAvailable(), preparingTask == nil,
              records.contains(where: {
                  $0.phase == .preparing || replacementRecord(for: $0)?.phase == .preparing
              }) else { return }
        preparingTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await self?.sleep(.seconds(5))
                } catch {
                    break
                }
                guard let self, !self.isRetired, self.serverAvailable() else { break }
                guard self.records.contains(where: {
                    $0.phase == .preparing || self.replacementRecord(for: $0)?.phase == .preparing
                }) else { break }
                self.sync()
            }
            self?.preparingTask = nil
        }
    }

    /// A realtime `download` event: an artifact finished or failed. Re-read
    /// the registry to pick up the row's new state.
    func handleRealtimeDownloadEvent() {
        sync()
    }
}
