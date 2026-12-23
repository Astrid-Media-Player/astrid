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
        guard !isRetired else { return }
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
                let record = upsert(entry: entry, facts: nil)
                await reconcile(record: record, entry: entry, policy: policy, scope: scope)
            }
            await reconcileAbsent(listed: listed, policy: policy, scope: scope)
            lastError = nil
            saveContext()
            reloadLocal()
            startPendingTransfers()
            startPreparingPollIfNeeded()
        } catch {
            lastError = Self.message(for: error)
        }
        notify()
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
                record.errorMessage = L10n.string("Silo could not prepare this download.")
            }
            return
        }
        switch entry.status {
        case "preparing":
            record.phase = .preparing
            record.errorMessage = nil
        case "ready", "downloading", "completed", "queued":
            record.phase = .waiting
            record.errorMessage = nil
        case "failed":
            record.phase = .failed
            record.errorMessage = L10n.string("Silo could not prepare this download.")
        default:
            break
        }
    }

    private func reconcileAbsent(
        listed: Set<String>, policy: DownloadPolicy?, scope: ProfileScope
    ) async {
        for record in records where !listed.contains(record.downloadID) {
            if record.pendingDelete {
                await finishQueuedDeletion(record, scope: scope)
                continue
            }
            if record.isPlayable {
                // The server no longer lists it, but the local copy remains
                // playable; stop fetching for it.
                cancelTransfer(record.downloadID)
                record.phase = .orphaned
                continue
            }
            cancelTransfer(record.downloadID)
            store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
            deleteRecord(record)
        }
    }

    private func handleRevoked(
        _ record: OfflineDownloadRecord, entry: DownloadEntry, policy: DownloadPolicy?, scope: ProfileScope
    ) async {
        cancelTransfer(record.downloadID)
        let removesLocal = policy?.capability.revokedRemovesLocal == true
        guard removesLocal else {
            if !record.isPlayable { record.phase = .revoked }
            return
        }
        store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        record.bytesDownloaded = 0
        record.mediaFileName = nil
        record.hasManifest = false
        record.manifestVersion = 0
        record.phase = .revoked
        record.errorMessage = nil
        record.pendingDelete = true
        await finishQueuedDeletion(record, scope: scope)
    }

    func finishQueuedDeletion(_ record: OfflineDownloadRecord, scope: ProfileScope) async {
        do {
            try await service.deleteDownload(id: record.downloadID, scope: scope)
            deleteRecord(record)
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            deleteRecord(record)
        } catch {
            // Stay queued; the next sync retries the confirmation.
            record.phase = .revoked
        }
    }

    func deleteRecord(_ record: OfflineDownloadRecord) {
        records.removeAll { $0.downloadID == record.downloadID }
        modelContext.delete(record)
    }

    func startPreparingPollIfNeeded() {
        guard preparingTask == nil, records.contains(where: { $0.phase == .preparing }) else { return }
        preparingTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await self?.sleep(.seconds(5))
                } catch {
                    break
                }
                guard let self, !self.isRetired else { break }
                guard self.records.contains(where: { $0.phase == .preparing }) else { break }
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

    // MARK: - Offline progress

    /// Queues a progress write from local playback. Coalesced by item.
    func queueProgress(mediaItemID: String, positionSeconds: Double, durationSeconds: Double) {
        guard !isRetired else { return }
        let positionMs = max(0, Int((positionSeconds * 1000).rounded()))
        let durationMs = max(0, Int((durationSeconds * 1000).rounded()))
        let serverURL = serverURL
        let profileID = profileID
        let descriptor = FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID && $0.mediaItemID == mediaItemID
            })
        if let record = (try? modelContext.fetch(descriptor))?.first {
            record.positionMs = positionMs
            record.durationMs = durationMs
            record.updatedAt = Self.timestamp(Date())
            record.queuedAt = Date()
            record.pending = true
        } else {
            modelContext.insert(OfflineProgressRecord(
                serverURL: serverURL, profileID: profileID, mediaItemID: mediaItemID,
                positionMs: positionMs, durationMs: durationMs,
                updatedAt: Self.timestamp(Date())))
        }
        saveContext()
        let stored = (try? modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))) ?? []
        pendingProgressCount = stored.filter(\.pending).count
        notify()
        flushOfflineProgress()
    }

    func flushOfflineProgress() {
        guard !isRetired else { return }
        let serverURL = serverURL
        let profileID = profileID
        let queued = (try? modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID },
            sortBy: [SortDescriptor(\.queuedAt, order: .forward)])))?.filter(\.pending) ?? []
        pendingProgressCount = queued.count
        guard !queued.isEmpty, progressTask == nil else { return }
        progressTask = Task { [weak self] in
            await self?.runProgressFlush(queued)
            self?.progressTask = nil
        }
    }

    private func runProgressFlush(_ queued: [OfflineProgressRecord]) async {
        guard let scope = await scope() else { return }
        let items = queued.map {
            DownloadProgressSyncItem(
                mediaItemID: $0.mediaItemID, positionMs: $0.positionMs,
                durationMs: $0.durationMs, updatedAt: $0.updatedAt)
        }
        do {
            let response = try await service.syncDownloadProgress(items, scope: scope)
            let succeeded = Set(response.items.filter { $0.status == "success" }.map(\.mediaItemID))
            let serverURL = serverURL
            let profileID = profileID
            let stored = (try? modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
                predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))) ?? []
            for record in stored where succeeded.contains(record.mediaItemID) {
                record.pending = false
            }
            saveContext()
            pendingProgressCount = stored.filter { $0.pending && !succeeded.contains($0.mediaItemID) }.count
            if !succeeded.isEmpty { notify() }
        } catch {
            // The queue stays for the next reconnect, foreground or sync.
        }
    }

    nonisolated static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    nonisolated static func message(for error: Error) -> String {
        if isOutOfSpaceError(error) {
            return L10n.string(
                "Not enough disk space to download this item. Free up some space and try again.")
        }
        if case DownloadFileTransferError.insufficientSpace = error {
            return L10n.string(
                "Not enough disk space to download this item. Free up some space and try again.")
        }
        switch error {
        case SiloAPIError.problem(let problem):
            if problem.status == 429 {
                return L10n.string("Silo's concurrent download or quota limit was reached. Try again later.")
            }
            if problem.status == 403 {
                return L10n.string("This profile is not allowed to download that.")
            }
            if problem.status == 404 {
                return L10n.string("That item is no longer available for this profile.")
            }
            if problem.status == 501 {
                return L10n.string("Silo cannot prepare the selected quality for this item.")
            }
            if problem.status == 503 {
                return L10n.string("Silo's download service is temporarily unavailable.")
            }
            return problem.explanation.isEmpty
                ? L10n.string("Silo refused the download request.")
                : problem.explanation
        case SiloAPIError.network:
            return L10n.string("Astrid couldn't reach the server.")
        default:
            return L10n.string("The download request failed.")
        }
    }
}
