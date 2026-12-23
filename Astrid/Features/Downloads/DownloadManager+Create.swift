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
}

@MainActor
extension DownloadManager {
    /// Creates one download or a series/season batch, following every page of
    /// the bounded batch response. Creation is never replayed automatically:
    /// after an uncertain answer the registry is re-read instead.
    func createDownload(_ command: DownloadCreateCommand) async throws -> DownloadCreateOutcome {
        if !command.series, let existing = matchingLocalRecord(command) {
            throw DownloadActionFailure(message: Self.duplicateMessage(for: existing))
        }
        let createKey = command.contentID + "|" + (command.episodeID ?? "") + "|"
            + (command.seasonNumber.map(String.init) ?? "") + "|"
            + (command.series ? "batch" : "single") + "|" + command.quality
        guard pendingCreateKeys.insert(createKey).inserted else {
            throw DownloadActionFailure(message: L10n.string("This download is already being added."))
        }
        defer { pendingCreateKeys.remove(createKey) }
        let policy = try await validatedCreatePolicy(command)
        guard let scope = await scope() else {
            throw DownloadActionFailure(message: L10n.string("Sign in again to download."))
        }
        let batchID: String? = command.series ? UUID().uuidString.lowercased() : nil
        let body = DownloadCreateRequest(
            contentID: command.contentID, episodeID: command.episodeID,
            mediaFileID: command.mediaFileID, quality: command.quality,
            series: command.series ? true : nil, seasonNumber: command.seasonNumber,
            batchID: batchID,
            expectedRevision: command.series ? nil : 0,
            expectedDownloadID: nil, caps: deviceCaps())
        var items: [DownloadEntry] = []
        var skipped: [DownloadSkipped] = []
        var cursor: String?
        var seenCursors = Set<String>()
        do {
            repeat {
                let response = try await service.createDownloads(body, cursor: cursor, scope: scope)
                items.append(contentsOf: response.items)
                skipped.append(contentsOf: response.skipped)
                await persistCreated(response.items, command: command, policy: policy, scope: scope)
                saveContext()
                reloadLocal()
                notify()
                guard response.page.hasMore, let next = response.page.nextCursor, !next.isEmpty,
                      seenCursors.insert(next).inserted else { break }
                cursor = next
            } while cursor != nil
            startPendingTransfers()
            startPreparingPollIfNeeded()
            saveContext()
            reloadLocal()
            notify()
            return DownloadCreateOutcome(items: items, skipped: skipped)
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
        case .revoked:
            return L10n.string("The previous download is still being removed. Try again once it is gone.")
        }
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
    ) async {
        for entry in entries {
            let facts: DownloadItemFacts
            if command.series {
                facts = DownloadItemFacts(
                    title: command.facts.title,
                    subtitle: command.facts.subtitle,
                    kind: "episode",
                    seriesID: command.contentID,
                    seasonNumber: command.seasonNumber,
                    episodeNumber: nil)
            } else {
                facts = command.facts
            }
            let record = upsert(entry: entry, facts: facts)
            await reconcile(record: record, entry: entry, policy: policy, scope: scope)
        }
    }

    /// Deletes a download locally and on the server. When the server cannot be
    /// reached, the tombstone keeps the confirmation queued for the next sync.
    /// Removes one local download directory and queues deletion of its Silo
    /// download entry. This never deletes the library title or media item:
    /// the only server operation is `DELETE /downloads/{id}`.
    func deleteDownload(_ downloadID: String) async {
        guard let record = storedRecord(downloadID), !isRetired else { return }
        cancelTransfer(downloadID)
        store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        record.bytesDownloaded = 0
        record.mediaFileName = nil
        record.hasManifest = false
        record.manifestVersion = 0
        record.hasReportedCompletion = false
        setQueuePriority(nil, downloadID: downloadID)
        record.phase = .revoked
        record.pendingDelete = true
        saveContext()
        notify()
        if let scope = await scope() {
            await finishQueuedDeletion(record, scope: scope)
            saveContext()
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
