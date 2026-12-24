//
//  DownloadManager+Sync.swift
//  Astrid
//
//  Registry reconciliation, preparing-row polling, revocation, subscription
//  sync and queued progress flush.
//

import Foundation
import SwiftData

@MainActor
extension DownloadManager {
    /// Starts a registry sync, coalescing a request that arrives while one is
    /// already running into one more pass.
    func sync() {
        guard !isRetired, serverAvailable() else { return }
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
            let entries = try await allEntries(scope: scope)
            let listed = Set(entries.map(\.id))
            for entry in entries where !Task.isCancelled {
                let facts = await syncedEpisodeFacts(for: entry)
                let record = upsert(entry: entry, facts: facts)
                guard saveContext() else {
                    notify()
                    return
                }
                await reconcile(record: record, entry: entry, policy: policy, scope: scope)
                guard saveContext() else {
                    notify()
                    return
                }
            }
            guard await reconcileAbsent(listed: listed, policy: policy, scope: scope) else {
                notify()
                return
            }
            lastError = nil
            guard saveContext() else {
                notify()
                return
            }
            reloadLocal()
            startPendingTransfers()
            startPreparingPollIfNeeded()
        } catch {
            lastError = Self.message(for: error, context: .registry)
        }
        notify()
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

    private func allEntries(scope: ProfileScope) async throws -> [DownloadEntry] {
        var entries: [DownloadEntry] = []
        var cursor: String?
        var seen = Set<String>()
        repeat {
            let page = try await service.listDownloads(scope: scope, cursor: cursor)
            entries.append(contentsOf: page.items)
            guard page.page.hasMore, let next = page.page.nextCursor, !next.isEmpty,
                  seen.insert(next).inserted else { break }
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
        listed: Set<String>, policy: DownloadPolicy?, scope: ProfileScope
    ) async -> Bool {
        for record in records where !listed.contains(record.downloadID) {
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
            store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
            deleteRecord(record)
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
        store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        _ = await finishQueuedDeletion(record, scope: scope)
    }

    @discardableResult
    func finishQueuedDeletion(_ record: OfflineDownloadRecord, scope: ProfileScope) async -> Bool {
        removeDeletedDownloadArtifacts(record)
        do {
            try await service.deleteDownload(id: record.downloadID, scope: scope)
            deleteRecord(record)
            return saveContext()
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            deleteRecord(record)
            return saveContext()
        } catch {
            // Stay queued; the next sync retries the confirmation.
            record.phase = .revoked
            return saveContext()
        }
    }

    private func removeDeletedDownloadArtifacts(_ record: OfflineDownloadRecord) {
        if let replacement = replacementRecords[record.downloadID] {
            removeReplacementStaging(replacement)
        }
        store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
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
