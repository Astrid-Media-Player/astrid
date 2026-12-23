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
                await reconcile(record: record, entry: entry, policy: policy, scope: scope)
            }
            await reconcileAbsent(listed: listed, policy: policy, scope: scope)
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
                if replacementRecord(for: record) != nil {
                    clearReplacementState(for: record, removeStaging: true)
                }
                record.phase = .orphaned
                continue
            }
            cancelTransfer(record.downloadID)
            if replacementRecord(for: record) != nil {
                clearReplacementState(for: record, removeStaging: true)
            }
            store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
            deleteRecord(record)
        }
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

    // MARK: - Offline progress

    /// Queues a progress write from local playback. Coalesced by item and
    /// throttled: ordinary samples update the managed row and persist/flush at
    /// most twice a second, while a stop/final sample or a reconnect saves and
    /// flushes immediately. `pendingProgressCount` only notifies the bridge
    /// when it changes, so playback does not stream library events.
    func queueProgress(
        mediaItemID: String, positionSeconds: Double, durationSeconds: Double,
        immediate: Bool = false
    ) {
        guard !isRetired else { return }
        let positionMs = max(0, Int((positionSeconds * 1000).rounded()))
        let durationMs = max(0, Int((durationSeconds * 1000).rounded()))
        let serverURL = serverURL
        let profileID = profileID
        let descriptor = FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID && $0.mediaItemID == mediaItemID
            })
        let existing: OfflineProgressRecord?
        do {
            existing = try modelContext.fetch(descriptor).first
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.queueProgress",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return
        }
        if let record = existing {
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
        let now = Date()
        let lastSaved = progressSavedAt[mediaItemID]
        if immediate {
            progressSaveTask?.cancel()
            progressSaveTask = nil
            persistQueuedProgress(mediaItemID: mediaItemID)
            flushOfflineProgress()
        } else if lastSaved == nil || now.timeIntervalSince(lastSaved ?? .distantPast) >= 0.5 {
            persistQueuedProgress(mediaItemID: mediaItemID)
            if now.timeIntervalSince(lastProgressFlushAt) >= 0.5 {
                flushOfflineProgress()
            }
        } else if progressSaveTask == nil {
            progressSaveTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
                guard let self, !self.isRetired else { return }
                self.progressSaveTask = nil
                self.persistQueuedProgress(mediaItemID: mediaItemID)
                self.flushOfflineProgress()
            }
        }
    }

    private func persistQueuedProgress(mediaItemID: String) {
        guard saveContext() else { return }
        progressSavedAt[mediaItemID] = Date()
        let serverURL = serverURL
        let profileID = profileID
        let stored: [OfflineProgressRecord]
        do {
            stored = try modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
                predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.persistQueuedProgress",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return
        }
        let newCount = stored.filter(\.pending).count
        if newCount != pendingProgressCount {
            pendingProgressCount = newCount
            notify()
        }
    }

    func flushOfflineProgress() {
        guard !isRetired else { return }
        guard saveContext() else { return }
        let serverURL = serverURL
        let profileID = profileID
        let queued: [OfflineProgressRecord]
        do {
            queued = try modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
                predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID },
                sortBy: [SortDescriptor(\.queuedAt, order: .forward)])).filter(\.pending)
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.flushOfflineProgress",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return
        }
        pendingProgressCount = queued.count
        guard !queued.isEmpty, progressTask == nil, serverAvailable() else { return }
        lastProgressFlushAt = Date()
        progressTask = Task { [weak self] in
            let again = await self?.runProgressFlush(queued) ?? false
            self?.progressTask = nil
            if again { self?.flushOfflineProgress() }
        }
    }

    /// Sends the snapshot captured when the flush began. A record that was
    /// updated while the request was in flight stays pending and is sent in
    /// the follow-up pass, so a newer position can never be discarded by an
    /// older acknowledgement.
    private func runProgressFlush(_ queued: [OfflineProgressRecord]) async -> Bool {
        guard serverAvailable(), let scope = await scope() else { return false }
        let items = queued.map {
            DownloadProgressSyncItem(
                mediaItemID: $0.mediaItemID, positionMs: $0.positionMs,
                durationMs: $0.durationMs, updatedAt: $0.updatedAt)
        }
        let sentAt = Dictionary(
            queued.map { ($0.mediaItemID, $0.updatedAt) }, uniquingKeysWith: { _, latest in latest })
        do {
            let response = try await service.syncDownloadProgress(items, scope: scope)
            let succeeded = Set(response.items.filter { $0.status == "success" }.map(\.mediaItemID))
            let serverURL = serverURL
            let profileID = profileID
            let stored: [OfflineProgressRecord]
            do {
                stored = try modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
                    predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))
            } catch {
                AstridPersistenceDiagnostics.recordReadFailure(
                    error, operation: "downloads.runProgressFlush",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
                return false
            }
            for record in stored where succeeded.contains(record.mediaItemID)
                && sentAt[record.mediaItemID] == record.updatedAt {
                record.pending = false
            }
            guard saveContext() else { return false }
            let newCount = stored.filter(\.pending).count
            if newCount != pendingProgressCount {
                pendingProgressCount = newCount
                notify()
            }
            return stored.contains(where: \.pending)
        } catch {
            // The queue stays for the next reconnect, foreground or sync.
            return false
        }
    }

    /// Silo's `429 rate_limited` carries the specific restriction in the
    /// problem detail: `concurrent download limit reached` or
    /// `download period limit reached`. Registry/subscription reads must not
    /// claim a download quota was hit; operations that create or fetch media
    /// surface the precise, actionable restriction.
    nonisolated static func rateLimitMessage(
        for problem: SiloProblem, context: ErrorContext
    ) -> String {
        let detail = (problem.detail + " " + problem.explanation).lowercased()
        let isConcurrent = detail.contains("concurrent")
        let isPeriod = detail.contains("period") || detail.contains("quota")
        guard context == .create || context == .transfer || context == .qualityChange else {
            return L10n.string("The server is busy right now. Try again shortly.")
        }
        if isConcurrent {
            return L10n.string(
                "The server is already preparing the maximum number of downloads. Wait for existing downloads to finish, then try again.")
        }
        if isPeriod {
            return L10n.string("This account has reached its download limit for now. Try again later.")
        }
        return L10n.string("The server is limiting downloads right now. Try again shortly.")
    }

    nonisolated static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    nonisolated enum ErrorContext {
        case create, transfer, qualityChange, registry, subscription, general
    }

    nonisolated static func message(
        for error: Error, context: ErrorContext = .general
    ) -> String {
        if isOutOfSpaceError(error) {
            return L10n.string(
                "Not enough disk space to download this item. Free up some space and try again.")
        }
        if case DownloadFileTransferError.corrupted = error {
            return L10n.string("The downloaded file was damaged. Download it again.")
        }
        if case SiloAPIError.problem(let problem) = error {
            return problemMessage(for: problem, context: context)
        }
        if case SiloAPIError.network = error {
            return L10n.string("Astrid couldn't reach the server.")
        }
        return L10n.string("The download request failed.")
    }

    private nonisolated static func problemMessage(
        for problem: SiloProblem, context: ErrorContext
    ) -> String {
        switch problem.status {
        case 429:
            return rateLimitMessage(for: problem, context: context)
        case 409 where context == .qualityChange:
            return L10n.string(
                "This download changed on the server. Refresh the library and try again.")
        case 403:
            return L10n.string("This profile is not allowed to download that.")
        case 404:
            return L10n.string("That item is no longer available for this profile.")
        case 501:
            return L10n.string("The server cannot prepare the selected quality for this item.")
        case 503:
            return L10n.string(
                "The server's download service is temporarily unavailable. Try again shortly.")
        default:
            return problem.explanation.isEmpty
                ? L10n.string("The server refused the download request.")
                : problem.explanation
        }
    }
}
