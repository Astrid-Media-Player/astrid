//
//  DownloadManager+QualityChange.swift
//  Astrid
//
//  Explicit quality replacement: Silo replaces the existing server entry in
//  place (same download id, new revision/quality) while Astrid downloads the
//  replacement into hidden staging. The original local record/file stays
//  playable until the new file is verified, then directories are swapped and
//  the superseded copy is deleted. Failure or cancellation keeps the original.
//

import Foundation
import SwiftData

@MainActor
extension DownloadManager {
    func replacementRecord(for record: OfflineDownloadRecord) -> DownloadReplacementRecord? {
        replacementRecords[record.downloadID]
    }

    func replacementRecord(for downloadID: String) -> DownloadReplacementRecord? {
        replacementRecords[downloadID]
    }

    /// Requests a replacement quality for a completed local download.
    func changeQuality(downloadID: String, to quality: String) async throws {
        let record = try validatedQualityChangeTarget(downloadID, quality: quality)
        guard queuedQuality(downloadID) == nil, pendingQualityChangeIDs.insert(downloadID).inserted else {
            throw DownloadActionFailure(
                message: L10n.string("A quality change is already in progress for this download."))
        }
        defer { pendingQualityChangeIDs.remove(downloadID) }
        guard let scope = await scope() else {
            throw DownloadActionFailure(message: L10n.string("Sign in again to download."))
        }
        let (_, option) = try await validatedQualityOption(quality)
        let guardRevision = replacementRecord(for: record)?.snapshot?.revision ?? record.revision
        let body = DownloadCreateRequest(
            contentID: record.contentID, episodeID: record.episodeID, mediaFileID: nil,
            quality: quality, series: nil, seasonNumber: nil, batchID: nil,
            expectedRevision: guardRevision, expectedDownloadID: record.downloadID,
            caps: deviceCaps())
        do {
            let response = try await service.createDownloads(body, cursor: nil, scope: scope)
            guard let entry = response.items.first(where: { $0.id == record.downloadID }) else {
                throw DownloadActionFailure(
                    message: L10n.string("The server did not return the updated download."))
            }
            guard beginReplacement(
                record, entry: entry, targetQuality: quality, qualityOption: option)
            else {
                throw DownloadActionFailure(
                    message: lastError ?? L10n.string("Could not save the local download library."))
            }
        } catch let limit as DownloadRateLimit {
            guard !isRetired, enqueueWait(
                .quality(id: downloadID, title: record.title, quality: quality, revision: guardRevision),
                limit: limit) else {
                throw DownloadActionFailure(message: lastError ?? L10n.string("Could not save the local download library."))
            }
        } catch let failure as DownloadActionFailure {
            throw failure
        } catch {
            throw DownloadActionFailure(
                message: Self.message(for: error, context: .qualityChange))
        }
    }

    private func validatedQualityChangeTarget(
        _ downloadID: String, quality: String
    ) throws -> OfflineDownloadRecord {
        guard !isRetired else {
            throw DownloadActionFailure(message: L10n.string("Downloads are no longer active."))
        }
        guard canChangeFiles else { throw DownloadActionFailure(message: storageBlockMessage) }
        guard let record = storedRecord(downloadID), record.isPlayable, !record.pendingDelete
        else {
            throw DownloadActionFailure(
                message: L10n.string("Only completed downloads can change quality."))
        }
        guard replacementRecord(for: record)?.phase.isActive != true else {
            throw DownloadActionFailure(
                message: L10n.string("A quality change is already in progress for this download."))
        }
        guard quality != record.quality else {
            throw DownloadActionFailure(
                message: L10n.string("This download is already at that quality."))
        }
        return record
    }

    private func validatedQualityOption(
        _ quality: String
    ) async throws -> (DownloadPolicy, DownloadQualityOption) {
        guard let policy = await capability(), policy.refusal == nil, policy.canTransfer else {
            throw DownloadActionFailure(
                message: L10n.string("This profile cannot download right now."))
        }
        guard let option = policy.qualities.first(where: { $0.preset == quality }) else {
            throw DownloadActionFailure(
                message: L10n.string("That quality is not offered for this profile."))
        }
        return (policy, option)
    }

    /// Cancels an active replacement, removes staging and keeps the original.
    func cancelQualityChange(_ downloadID: String) async {
        guard let row = replacementRecords[downloadID], row.phase.isActive else { return }
        removeWait(downloadID)
        let task = replacementTasks.removeValue(forKey: downloadID)
        task?.cancel()
        await task?.value
        guard let live = replacementRecords[downloadID], live.phase.isActive else { return }
        removeReplacementStaging(live)
        live.phase = .cancelled
        live.errorMessage = nil
        live.stagingID = nil
        live.bytesDownloaded = 0
        live.updatedAt = Date()
        guard saveContext() else {
            notify()
            return
        }
        notify()
        emitQualityOutcome(downloadID, outcome: "cancelled", error: nil)
    }

    // MARK: - Sync integration

    func updateExistingRecord(
        _ existing: OfflineDownloadRecord, entry: DownloadEntry,
        facts: DownloadItemFacts?
    ) -> OfflineDownloadRecord {
        // Revocation policy decides whether the file goes away, even when
        // the server also advanced its revision.
        if entry.status == "revoked" {
            existing.serverStatus = entry.status
            return existing
        }
        if let replacement = replacementRecord(for: existing) {
            if var snapshot = replacement.snapshot {
                snapshot.update(from: entry)
                replacement.snapshot = snapshot
            } else {
                replacement.snapshot = DownloadReplacementSnapshot(entry: entry, quality: nil)
            }
            if !entry.quality.isEmpty { replacement.quality = entry.quality }
            replacement.updatedAt = Date()
            if let facts, !facts.title.isEmpty { existing.title = facts.title }
            existing.updatedAt = Date()
            return existing
        }
        // A listing requested before a newer answer landed describes the past.
        // Adopting its revision would make the next sync discard this copy.
        guard entry.revision >= existing.revision else { return existing }
        let isSuperseded = entry.revision > existing.revision && existing.phase != .missing
        if isSuperseded {
            cancelTransfer(existing.downloadID)
            existing.bytesDownloaded = 0
            existing.mediaFileName = nil
            existing.hasManifest = false
            existing.manifestVersion = 0
            existing.hasReportedCompletion = false
            existing.errorMessage = nil
            existing.phase = .waiting
        }
        existing.apply(entry)
        applyExistingFacts(existing, entry: entry, facts: facts)
        existing.updatedAt = Date()
        // The old copy goes only once the row stops describing it.
        if isSuperseded, saveContext() { _ = removeLocalFiles(existing.downloadID) }
        return existing
    }

    private func applyExistingFacts(
        _ existing: OfflineDownloadRecord, entry: DownloadEntry, facts: DownloadItemFacts?
    ) {
        if existing.phase == .missing,
           existing.errorMessage == nil || existing.errorMessage?.isEmpty == true {
            existing.errorMessage = L10n.string(
                "The downloaded file was removed from this Mac. Download it again to watch offline.")
        }
        if let facts {
            if !facts.title.isEmpty { existing.title = facts.title }
            existing.subtitle = facts.subtitle ?? existing.subtitle
            existing.kind = facts.kind
            if let seriesID = facts.seriesID { existing.seriesID = seriesID }
            if let season = facts.seasonNumber { existing.seasonNumber = season }
            if let episode = facts.episodeNumber { existing.episodeNumber = episode }
        }
        if let episodeID = entry.episodeID { existing.episodeID = episodeID }
    }

    func reconcileReplacement(
        _ record: OfflineDownloadRecord, entry: DownloadEntry, scope: ProfileScope
    ) async {
        guard let row = replacementRecord(for: record), var snapshot = row.snapshot else { return }
        snapshot.update(from: entry)
        row.snapshot = snapshot
        if !snapshot.quality.isEmpty { row.quality = snapshot.quality }
        if row.phase.isTerminal || entry.status == "revoked" {
            if !saveContext() { notify() }
            return
        }
        if entry.status == "failed" {
            failReplacement(
                row,
                message: L10n.string(
                    "The server couldn't prepare this quality. Your original download is still available."))
            return
        }
        if entry.status == "preparing" {
            row.phase = .preparing
            guard saveContext() else {
                notify()
                return
            }
            notify()
            startPreparingPollIfNeeded()
            return
        }
        if row.phase == .preparing {
            row.phase = .downloading
            row.errorMessage = nil
            if row.stagingID == nil { row.stagingID = UUID().uuidString.lowercased() }
        }
        guard saveContext() else {
            notify()
            return
        }
        notify()
        startReplacementTransfer(record)
    }

    func startReplacementWorkIfNeeded() {
        for record in records {
            switch replacementRecord(for: record)?.phase {
            case .preparing:
                startPreparingPollIfNeeded()
            case .downloading:
                startReplacementTransfer(record)
            default:
                break
            }
        }
    }

    // MARK: - Setup

    @discardableResult
    private func beginReplacement(
        _ record: OfflineDownloadRecord, entry: DownloadEntry,
        targetQuality: String, qualityOption: DownloadQualityOption
    ) -> Bool {
        if let old = replacementRecords[record.downloadID] {
            removeReplacementStaging(old)
            modelContext.delete(old)
            replacementRecords.removeValue(forKey: record.downloadID)
        }
        var snapshot = DownloadReplacementSnapshot(entry: entry, quality: qualityOption)
        snapshot.quality = entry.quality.isEmpty ? targetQuality : entry.quality
        let phase: DownloadReplacementPhase
        if entry.status == "failed" {
            phase = .failed
        } else if entry.status == "preparing" {
            phase = .preparing
        } else {
            phase = .downloading
        }
        let row = DownloadReplacementRecord(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
            quality: snapshot.quality, phase: phase, snapshot: snapshot)
        if phase == .failed {
            row.errorMessage = L10n.string(
                "The server couldn't prepare this quality. Your original download is still available.")
        }
        if phase.isActive { row.stagingID = UUID().uuidString.lowercased() }
        modelContext.insert(row)
        replacementRecords[record.downloadID] = row
        record.updatedAt = Date()
        guard saveContext() else {
            notify()
            return false
        }
        notify()
        switch phase {
        case .preparing:
            startPreparingPollIfNeeded()
        case .downloading:
            startReplacementTransfer(record)
        case .failed:
            emitQualityOutcome(row.downloadID, outcome: "failed", error: row.errorMessage)
        case .cancelled:
            break
        }
        return true
    }

    private func startReplacementTransfer(_ record: OfflineDownloadRecord) {
        let downloadID = record.downloadID
        guard !isRetired, !awaitingRegistryRefresh, canChangeFiles, !isHeldForNetwork,
              replacementRecords[downloadID]?.phase == .downloading,
              waits[downloadID] == nil, replacementTasks[downloadID] == nil else { return }
        if let row = replacementRecords[downloadID], row.stagingID == nil {
            row.stagingID = UUID().uuidString.lowercased()
            guard saveContext() else {
                notify()
                return
            }
        }
        replacementTasks[downloadID] = Task { [weak self] in
            await self?.runReplacementTransfer(downloadID)
            guard let self else { return }
            self.replacementTasks[downloadID] = nil
            // Stopped by a limited network that has since gone away.
            if Task.isCancelled { self.startReplacementTransfer(record) }
            self.notify()
        }
    }

    // MARK: - Transfer

    struct ReplacementTransferJob {
        let record: OfflineDownloadRecord
        let row: DownloadReplacementRecord
        let snapshot: DownloadReplacementSnapshot
        let stagingID: String
        let stagingStore: OfflineDownloadStore
    }

    private func activeReplacementJob(for downloadID: String) -> ReplacementTransferJob? {
        guard let record = storedRecord(downloadID),
              let row = replacementRecords[downloadID], row.phase == .downloading,
              let snapshot = row.snapshot, let stagingID = row.stagingID else { return nil }
        return ReplacementTransferJob(
            record: record, row: row, snapshot: snapshot, stagingID: stagingID,
            stagingStore: OfflineDownloadStore(root: replacementStagingRoot(stagingID)))
    }

    private func runReplacementTransfer(_ downloadID: String) async {
        guard !Task.isCancelled, let job = activeReplacementJob(for: downloadID) else { return }
        guard isStorageAvailable else {
            failReplacement(
                job.row,
                message: storageIssue
                    ?? L10n.string("The download folder isn't available. The original download is still available."))
            return
        }
        guard let scope = await scope() else {
            failReplacement(job.row, message: L10n.string("Sign in again to download."))
            return
        }
        do {
            let manifest = try await replacementManifest(
                job.record, snapshot: job.snapshot, stagingStore: job.stagingStore, scope: scope)
            guard try passReplacementDiskCheck(
                job.row, record: job.record, snapshot: job.snapshot,
                stagingStore: job.stagingStore, manifest: manifest) else { return }
            guard let result = try await transferReplacementMedia(
                job.record, row: job.row, stagingStore: job.stagingStore,
                manifest: manifest, scope: scope) else { return }
            try verifyReplacementResult(
                result, manifest: manifest, stagingStore: job.stagingStore)
            try await finalizeReplacement(job, manifest: manifest, result: result, scope: scope)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if let limit = error as? DownloadRateLimit {
                if enqueueWait(.replacement, limit: limit, key: downloadID) { return }
            }
            failReplacement(job.row, message: replacementFailureMessage(error))
        }
    }

    private func verifyReplacementResult(
        _ result: DownloadFileResult, manifest: DownloadManifest,
        stagingStore: OfflineDownloadStore
    ) throws {
        if let expected = manifest.integrity.expectedBytes, expected > 0,
           result.totalBytes != expected {
            throw DownloadFileTransferError.incomplete(
                expected: expected, written: result.totalBytes)
        }
        if let expectedHash = stagingStore.normalizedSHA256(
            manifest.integrity.mediaFileHash) {
            let partial = stagingStore.partialURL(
                serverURL: serverURL, profileID: profileID, downloadID: manifest.downloadID)
            guard let hash = stagingStore.sha256Hex(of: partial) else {
                throw DownloadFileTransferError.localFile
            }
            guard hash == expectedHash else {
                throw DownloadFileTransferError.corrupted
            }
        }
    }

    private func replacementManifest(
        _ record: OfflineDownloadRecord, snapshot: DownloadReplacementSnapshot,
        stagingStore: OfflineDownloadStore, scope: ProfileScope
    ) async throws -> DownloadManifest {
        let downloadID = record.downloadID
        if let raw = stagingStore.readManifest(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID),
           let manifest = try? JSONDecoder().decode(DownloadManifest.self, from: raw),
           manifest.revision >= snapshot.revision {
            return manifest
        }
        let response = try await service.downloadManifest(id: downloadID, scope: scope)
        try stagingStore.ensureDirectory(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        try stagingStore.writeManifest(
            response.raw, serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        try await fetchAssets(
            response.manifest, record: record, scope: scope, store: stagingStore)
        return response.manifest
    }

    private func transferReplacementMedia(
        _ record: OfflineDownloadRecord, row: DownloadReplacementRecord,
        stagingStore: OfflineDownloadStore, manifest: DownloadManifest, scope: ProfileScope
    ) async throws -> DownloadFileResult? {
        guard !Task.isCancelled else { return nil }
        let downloadID = record.downloadID
        let partial = stagingStore.partialURL(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        let held = stagingStore.partialByteCount(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        row.bytesDownloaded = held
        guard saveContext() else { return nil }
        notify()
        let result = try await fileTransfer.transfer(
            downloadID: downloadID, scope: scope, partialURL: partial
        ) { [weak self] written, total in
            Task { @MainActor [weak self] in
                self?.replacementProgressReported(
                    downloadID: downloadID, written: written, total: total)
            }
        }
        guard !Task.isCancelled, let live = replacementRecords[downloadID],
              live.phase == .downloading else { return nil }
        return result
    }

    private func replacementProgressReported(downloadID: String, written: Int64, total: Int64?) {
        guard let row = replacementRecords[downloadID], row.phase == .downloading else { return }
        row.bytesDownloaded = written
        if let total, total > 0, var snapshot = row.snapshot {
            snapshot.fileSize = total
            row.snapshot = snapshot
        }
        reportProgress(isComplete: written == total)
    }

    private func passReplacementDiskCheck(
        _ row: DownloadReplacementRecord, record: OfflineDownloadRecord,
        snapshot: DownloadReplacementSnapshot, stagingStore: OfflineDownloadStore,
        manifest: DownloadManifest
    ) throws -> Bool {
        let expected = manifest.integrity.expectedBytes
            ?? (manifest.fileSize > 0 ? manifest.fileSize : snapshot.fileSize)
        guard expected > 0, let available = availableDiskBytes() else { return true }
        let held = stagingStore.partialByteCount(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        let remaining = max(0, expected - held)
        let margin = min(64 * 1024 * 1024, max(1024 * 1024, remaining / 20))
        guard available < remaining + margin else { return true }
        failReplacement(
            row,
            message: L10n.string(
                "Not enough disk space to change quality. Your original download is still available."))
        return false
    }

    private func replacementFailureMessage(_ error: Error) -> String {
        if Self.isOutOfSpaceError(error) {
            return L10n.string(
                "Not enough disk space to change quality. Your original download is still available.")
        }
        if case DownloadFileTransferError.corrupted = error {
            return L10n.string(
                "The replacement download was damaged. Your original download is still available.")
        }
        return L10n.string(
            "The quality change didn't complete. Your original download is still available.")
    }
}
