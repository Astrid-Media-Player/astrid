//
//  DownloadManager+Create.swift
//  Astrid
//
//  Download creation (single, season, series with bounded page following),
//  local deletion and subscription mutations.
//

import Foundation
import SwiftData

nonisolated struct DownloadActionFailure: Error, Equatable, Sendable {
    let message: String
}

nonisolated struct DownloadCreateOutcome: Equatable, Sendable {
    let items: [DownloadEntry]
    let skipped: [DownloadSkipped]
    var queued = false
}

extension DownloadCreateCommand {
    var createKey: String {
        contentID + "|" + (episodeID ?? "") + "|" + (seasonNumber.map(String.init) ?? "")
            + "|" + (series ? "batch" : "single") + "|" + quality
    }
}

@MainActor
extension DownloadManager {
    /// Creates one download or a series/season batch, following every page of
    /// the bounded batch response. Creation is never replayed automatically:
    /// after an uncertain answer the registry is re-read instead.
    func createDownload(_ command: DownloadCreateCommand) async throws -> DownloadCreateOutcome {
        let createKey = command.createKey
        guard !hasQueuedCreate(command), pendingCreateKeys.insert(createKey).inserted else {
            throw DownloadActionFailure(message: L10n.string("This download is already being added."))
        }
        defer { pendingCreateKeys.remove(createKey) }
        switch try await prepareExplicitCreate(command) {
        case .reusing(let items):
            return DownloadCreateOutcome(items: items, skipped: [])
        case .proceed(let reDownloaded):
            return try await createOnServer(command, reDownloaded: reDownloaded)
        }
    }

    func createOnServer(
        _ command: DownloadCreateCommand, reDownloaded: [DownloadEntry],
        batchID: String? = nil, cursor initialCursor: String? = nil
    ) async throws -> DownloadCreateOutcome {
        let policy = try await validatedCreatePolicy(command)
        guard let scope = await scope() else {
            throw DownloadActionFailure(message: L10n.string("Sign in again to download."))
        }
        let body = createRequest(command, batchID: batchID)
        var items: [DownloadEntry] = []
        var skipped: [DownloadSkipped] = []
        var cursor = initialCursor
        var seenCursors = Set<String>()
        do {
            repeat {
                let response = try await service.createDownloads(body, cursor: cursor, scope: scope)
                items.append(contentsOf: response.items)
                skipped.append(contentsOf: response.skipped)
                try await persistCreated(
                    response.items, command: command, policy: policy, scope: scope)
                guard saveContext() else {
                    throw DownloadActionFailure(
                        message: lastError ?? L10n.string("Could not save the local download library."))
                }
                reloadLocal()
                notify()
                guard response.page.hasMore, let next = response.page.nextCursor, !next.isEmpty,
                      seenCursors.insert(next).inserted else { break }
                cursor = next
            } while cursor != nil
            startPendingTransfers()
            startPreparingPollIfNeeded()
            guard saveContext() else {
                throw DownloadActionFailure(
                    message: lastError ?? L10n.string("Could not save the local download library."))
            }
            reloadLocal()
            notify()
            let reusedIDs = Set(reDownloaded.map(\.id))
            let combined = reDownloaded + items.filter { !reusedIDs.contains($0.id) }
            return DownloadCreateOutcome(items: combined, skipped: skipped)
        } catch let limit as DownloadRateLimit {
            guard !isRetired, enqueueWait(.create(command, batchID: body.batchID, cursor: cursor), limit: limit) else {
                throw DownloadActionFailure(message: lastError ?? L10n.string("Could not save the local download library."))
            }
            startPendingTransfers()
            startPreparingPollIfNeeded()
            return DownloadCreateOutcome(items: reDownloaded + items, skipped: skipped, queued: true)
        } catch let failure as DownloadActionFailure {
            saveContext()
            sync()
            throw failure
        } catch {
            // The request is non-retryable: reconcile the registry to pick up
            // any page that did land, and report the failure.
            saveContext()
            sync()
            let message = Self.message(for: error, context: .create)
            if items.isEmpty {
                throw DownloadActionFailure(message: message)
            }
            throw DownloadActionFailure(
                message: L10n.string("{message} Some episodes were already added.", arguments: [
                    "message": message
                ]))
        }
    }

    private enum ExplicitCreatePreparation {
        case reusing([DownloadEntry])
        case proceed([DownloadEntry])
    }

    /// Handles rows that already exist locally when the viewer explicitly
    /// starts a download again. A missing completed row is re-fetched from its
    /// existing server download; a different quality replaces it first.
    private func prepareExplicitCreate(
        _ command: DownloadCreateCommand
    ) async throws -> ExplicitCreatePreparation {
        guard isStorageAvailable else {
            throw DownloadActionFailure(
                message: storageIssue
                    ?? L10n.string("The download folder isn't available. Reconnect the drive or choose another folder in Settings."))
        }
        var prepared: [DownloadEntry] = []
        if !command.series, let existing = matchingLocalRecord(command) {
            if existing.phase == .missing {
                if command.quality == existing.quality {
                    prepared.append(syntheticEntry(for: existing))
                    prepareRecordForRedownload(existing)
                    return .reusing(prepared)
                }
                await deleteDownload(existing.downloadID)
                guard storedRecord(existing.downloadID) == nil else {
                    throw DownloadActionFailure(
                        message: L10n.string(
                            "The missing download is still being removed. Try again shortly."))
                }
                return .proceed(prepared)
            }
            throw DownloadActionFailure(message: Self.duplicateMessage(for: existing))
        }
        if command.series {
            for record in records where record.phase == .missing
                && (record.seriesID == command.contentID || record.contentID == command.contentID)
                && (command.seasonNumber == nil || record.seasonNumber == command.seasonNumber)
                && record.quality == command.quality {
                prepared.append(syntheticEntry(for: record))
                prepareRecordForRedownload(record)
            }
        }
        return .proceed(prepared)
    }

    /// An existing local row for the same single title: an episode is matched
    /// by its episode id, a movie by content id with no episode. A batch
    /// request is left to Silo, which keeps existing rows in place.
    private func matchingLocalRecord(_ command: DownloadCreateCommand) -> OfflineDownloadRecord? {
        records.first { record in
            if let episodeID = command.episodeID {
                return record.episodeID == episodeID && record.contentID == command.contentID
            }
            return record.episodeID == nil && record.contentID == command.contentID
        }
    }

    private func syntheticEntry(for record: OfflineDownloadRecord) -> DownloadEntry {
        DownloadEntry(
            id: record.downloadID, contentID: record.contentID, episodeID: record.episodeID,
            batchID: record.batchID, fileSize: record.fileSize, status: record.serverStatus,
            quality: record.quality, effectiveQuality: record.effectiveQuality,
            deliveryFormat: record.deliveryFormat, targetBitrateKbps: record.targetBitrateKbps,
            revision: record.revision, createdAt: record.createdAt,
            completedAt: record.completedAt)
    }

    private static func duplicateMessage(for record: OfflineDownloadRecord) -> String {
        switch record.phase {
        case .ready, .orphaned:
            return L10n.string("This item is already downloaded on this Mac.")
        case .waiting, .preparing, .downloading:
            return L10n.string("This item is already downloading.")
        case .paused:
            return L10n.string("This download is paused. Resume or remove it in Downloads.")
        case .failed:
            return L10n.string("A previous download failed. Retry or remove it in Downloads.")
        case .missing:
            return L10n.string("The downloaded file was removed from this Mac. Download it again.")
        case .revoked:
            return L10n.string("The previous download is still being removed. Try again once it is gone.")
        }
    }

    private func createRequest(_ command: DownloadCreateCommand, batchID: String?) -> DownloadCreateRequest {
        DownloadCreateRequest(
            contentID: command.contentID, episodeID: command.episodeID,
            mediaFileID: command.mediaFileID, quality: command.quality,
            series: command.series ? true : nil, seasonNumber: command.seasonNumber,
            batchID: command.series ? (batchID ?? UUID().uuidString.lowercased()) : nil,
            expectedRevision: command.series ? nil : 0,
            expectedDownloadID: nil, caps: deviceCaps())
    }

    private func validatedCreatePolicy(_ command: DownloadCreateCommand) async throws -> DownloadPolicy {
        guard !isRetired else { throw DownloadActionFailure(message: L10n.string("Downloads are no longer active.")) }
        guard let policy = await capability(), policy.refusal == nil else {
            throw DownloadActionFailure(message: L10n.string("This profile cannot download right now."))
        }
        if command.series {
            guard policy.canBatch else {
                throw DownloadActionFailure(message: L10n.string("This server cannot download whole seasons or series."))
            }
            if command.quality != DownloadPolicy.originalPreset, policy.capability.bulkQuality != true {
                throw DownloadActionFailure(message: L10n.string("This server can only batch-download the original quality."))
            }
        } else if !policy.canTransfer {
            throw DownloadActionFailure(message: L10n.string("This server cannot create this download right now."))
        }
        guard policy.qualities.contains(where: { $0.preset == command.quality }) else {
            throw DownloadActionFailure(message: L10n.string("That quality is not offered for this profile."))
        }
        return policy
    }

    private func persistCreated(
        _ entries: [DownloadEntry], command: DownloadCreateCommand,
        policy: DownloadPolicy, scope: ProfileScope
    ) async throws {
        for entry in entries {
            let facts = if command.series {
                await episodeFacts(for: entry, command: command)
            } else {
                command.facts
            }
            let record = upsert(entry: entry, facts: facts)
            guard saveContext() else {
                throw DownloadActionFailure(
                    message: lastError ?? L10n.string("Could not save the local download library."))
            }
            await reconcile(record: record, entry: entry, policy: policy, scope: scope)
            guard saveContext() else {
                throw DownloadActionFailure(
                    message: lastError ?? L10n.string("Could not save the local download library."))
            }
        }
    }

    /// A batch response names episode ids only. Every row gets its own title,
    /// numbering and series metadata from the loaded title model, or from the
    /// resolver when a row arrived outside a title-page create. The season /
    /// series command facts are never copied onto an episode row.
    private func episodeFacts(
        for entry: DownloadEntry, command: DownloadCreateCommand
    ) async -> DownloadItemFacts {
        if let episodeID = entry.episodeID {
            if let mapped = command.episodeFacts[episodeID] { return mapped }
            if let resolved = await episodeFactsResolver?(episodeID, command.contentID) {
                return resolved
            }
        }
        return DownloadItemFacts(
            title: DownloadManager.fallbackEpisodeTitle(),
            subtitle: command.seasonNumber.map {
                L10n.string("Season {number}", arguments: ["number": String($0)])
            },
            kind: "episode",
            seriesID: command.contentID,
            seasonNumber: command.seasonNumber,
            episodeNumber: nil)
    }

    /// Deletes a download locally and on the server. When the server cannot be
    /// reached, the tombstone keeps the confirmation queued for the next sync.
    /// Removes one local download directory and queues deletion of its Silo
    /// download entry. This never deletes the library title or media item:
    /// the only server operation is `DELETE /downloads/{id}`.
    func deleteDownload(_ downloadID: String) async {
        if !isRetired, waits[downloadID]?.operation?.title != nil {
            removeWait(downloadID)
            saveContext()
            notify()
            return
        }
        guard let record = storedRecord(downloadID), !isRetired else { return }
        if let pending = queuedQuality(downloadID) { removeWait(pending.key) }
        cancelTransfer(downloadID)
        let replacement = replacementRecords[downloadID]
        clearReplacementState(for: record, removeStaging: false)
        record.bytesDownloaded = 0
        record.mediaFileName = nil
        record.hasManifest = false
        record.manifestVersion = 0
        record.hasReportedCompletion = false
        setQueuePriority(nil, downloadID: downloadID)
        record.phase = .revoked
        record.pendingDelete = true
        // Persist the tombstone before touching local files: if the save
        // fails, the playable download and its media remain intact.
        guard saveContext() else {
            notify()
            return
        }
        if let replacement {
            removeReplacementStaging(replacement)
        }
        store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        notify()
        if let scope = await scope() {
            _ = await finishQueuedDeletion(record, scope: scope)
            _ = saveContext()
            reloadLocal()
            notify()
        }
    }

    /// Cancels every transfer and removes every local download and its server
    /// entry. Used by the storage settings destructive "Remove all" action.
    func deleteAllDownloads() async {
        let ids = records.map(\.downloadID)
        for id in ids where !isRetired {
            await deleteDownload(id)
        }
    }
}
