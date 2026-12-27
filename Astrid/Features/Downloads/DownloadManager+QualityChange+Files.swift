//
//  DownloadManager+QualityChange+Files.swift
//  Astrid
//
//  Directory staging/swap, final verification and failure handling for an
//  explicit quality replacement. The original copy stays untouched until the
//  verified replacement replaces it.
//

import Foundation
import SwiftData

@MainActor
extension DownloadManager {
    func finalizeReplacement(
        _ job: ReplacementTransferJob, manifest: DownloadManifest,
        result: DownloadFileResult, scope: ProfileScope
    ) async throws {
        let record = job.record
        let downloadID = record.downloadID
        let fileName = job.stagingStore.friendlyMediaFileName(
            manifest: manifest, fileExtension: result.suggestedExtension,
            fallback: record.title.isEmpty ? downloadID : record.title)
        try job.stagingStore.finalizeMedia(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID, fileName: fileName)
        let stagedDir = job.stagingStore.directory(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        guard FileManager.default.fileExists(atPath: stagedDir.appendingPathComponent(fileName).path)
        else {
            throw DownloadFileTransferError.incomplete(
                expected: manifest.integrity.expectedBytes ?? result.totalBytes, written: 0)
        }
        guard !Task.isCancelled, let liveRecord = storedRecord(downloadID),
              let liveRow = replacementRecords[downloadID],
              liveRow.phase == .downloading, liveRow.stagingID == job.stagingID else {
            removeReplacementStaging(job.row)
            return
        }
        try swapReplacementDirectories(
            liveRecord, stagedDir: stagedDir, stagingID: job.stagingID)
        let old = ReplacementRecordFields(liveRecord)
        applyReplacementSuccess(
            liveRecord, snapshot: job.snapshot, manifest: manifest,
            result: result, fileName: fileName)
        liveRecord.updatedAt = Date()
        let completedRow = replacementRecords[downloadID]
        do {
            if let completedRow {
                modelContext.delete(completedRow)
            }
            try saveHandler(modelContext)
            if completedRow != nil {
                replacementRecords.removeValue(forKey: downloadID)
            }
        } catch {
            modelContext.rollback()
            restoreReplacementDirectories(liveRecord, stagingID: job.stagingID)
            old.restore(to: liveRecord)
            failReplacement(
                job.row,
                message: L10n.string(
                    "The quality change couldn't be saved. Your original download is still available."))
            return
        }
        cleanupReplacementBackup(job.stagingID)
        removeReplacementStagingRoot(job.stagingID)
        mediaVerificationStamps.removeValue(forKey: downloadID)
        notify()
        await reportStatus(liveRecord, status: "completed", scope: scope)
        _ = saveContext()
        notify()
        emitQualityOutcome(
            downloadID, outcome: "completed", error: nil,
            quality: job.snapshot.quality.isEmpty ? liveRecord.quality : job.snapshot.quality,
            bitrateKbps: job.snapshot.qualityBitrateKbps,
            maxHeight: job.snapshot.qualityMaxHeight)
    }

    private func applyReplacementSuccess(
        _ record: OfflineDownloadRecord, snapshot: DownloadReplacementSnapshot,
        manifest: DownloadManifest, result: DownloadFileResult, fileName: String
    ) {
        record.revision = snapshot.revision
        record.quality = snapshot.quality.isEmpty ? record.quality : snapshot.quality
        record.effectiveQuality = snapshot.effectiveQuality.isEmpty
            ? record.effectiveQuality : snapshot.effectiveQuality
        record.deliveryFormat = snapshot.deliveryFormat.isEmpty
            ? record.deliveryFormat : snapshot.deliveryFormat
        record.targetBitrateKbps = snapshot.targetBitrateKbps
        record.serverStatus = snapshot.status == "failed" ? "ready" : snapshot.status
        record.fileSize = result.totalBytes
        record.bytesDownloaded = result.totalBytes
        if manifest.durationSeconds > 0 { record.durationSeconds = manifest.durationSeconds }
        record.mediaFileName = fileName
        record.manifestVersion = manifest.manifestVersion
        record.hasManifest = true
        record.phase = .ready
        record.errorMessage = nil
        record.hasReportedCompletion = false
        record.completedAt = snapshot.completedAt ?? Self.timestamp(Date())
    }

    // MARK: - Replacement filesystem and bookkeeping

    private func swapReplacementDirectories(
        _ record: OfflineDownloadRecord, stagedDir: URL, stagingID: String
    ) throws {
        let manager = FileManager.default
        let realDir = store.directory(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        let backup = replacementBackupRoot(stagingID)
        try manager.createDirectory(at: replacementBaseURL, withIntermediateDirectories: true)
        guard !manager.fileExists(atPath: backup.path) else {
            throw ReplacementSwapInterrupted()
        }
        let hadOld = manager.fileExists(atPath: realDir.path)
        if hadOld { try manager.moveItem(at: realDir, to: backup) }
        do {
            try manager.createDirectory(
                at: realDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: stagedDir, to: realDir)
        } catch {
            if hadOld, manager.fileExists(atPath: backup.path) {
                try? manager.moveItem(at: backup, to: realDir)
            }
            throw error
        }
    }

    private func restoreReplacementDirectories(
        _ record: OfflineDownloadRecord, stagingID: String
    ) {
        let realDir = store.directory(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        _ = recoverReplacementDirectory(
            realDir: realDir,
            backup: replacementBackupRoot(stagingID),
            stagingRoot: replacementStagingRoot(stagingID))
    }

    /// Restores the pre-swap directory from its backup. Any half-swapped new
    /// directory is parked under staging so a failed restore can put it back;
    /// the original download directory is never deleted before the backup has
    /// been moved into place.
    @discardableResult
    func recoverReplacementDirectory(
        realDir: URL, backup: URL, stagingRoot: URL
    ) -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: backup.path) else { return false }
        var parked: URL?
        do {
            if manager.fileExists(atPath: realDir.path) {
                try manager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                let candidate = stagingRoot.appendingPathComponent(
                    "interrupted-\(UUID().uuidString.lowercased())", isDirectory: true)
                try manager.moveItem(at: realDir, to: candidate)
                parked = candidate
            }
            try manager.createDirectory(
                at: realDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: backup, to: realDir)
            return true
        } catch {
            if let parked, !manager.fileExists(atPath: realDir.path) {
                try? manager.moveItem(at: parked, to: realDir)
            }
            return false
        }
    }

    /// Reconciles a replacement interrupted between the directory swap and the
    /// database save: the original is restored and the unverified replacement
    /// is discarded, so the row and filesystem agree again.
    @discardableResult
    func recoverInterruptedReplacement(
        for record: OfflineDownloadRecord, row: DownloadReplacementRecord
    ) -> Bool {
        guard let stagingID = row.stagingID else { return false }
        let realDir = store.directory(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        let backup = replacementBackupRoot(stagingID)
        guard FileManager.default.fileExists(atPath: backup.path) else { return false }
        guard recoverReplacementDirectory(
            realDir: realDir, backup: backup,
            stagingRoot: replacementStagingRoot(stagingID))
        else { return false }
        row.phase = .failed
        row.errorMessage = L10n.string(
            "The quality change was interrupted. Your original download is still available.")
        row.stagingID = nil
        row.bytesDownloaded = 0
        row.updatedAt = Date()
        removeReplacementStagingRoot(stagingID)
        cleanupReplacementBackup(stagingID)
        return true
    }

    func failReplacement(_ row: DownloadReplacementRecord, message: String) {
        guard row.phase.isActive else { return }
        if let record = storedRecord(row.downloadID) {
            _ = recoverInterruptedReplacement(for: record, row: row)
        }
        removeReplacementStaging(row)
        row.phase = .failed
        row.errorMessage = message
        // A backup that could not be moved back is the original download. Keep
        // its id so the next reload tries again.
        if let stagingID = row.stagingID,
           !FileManager.default.fileExists(atPath: replacementBackupRoot(stagingID).path) {
            row.stagingID = nil
        }
        row.bytesDownloaded = 0
        row.updatedAt = Date()
        saveContext()
        notify()
        emitQualityOutcome(row.downloadID, outcome: "failed", error: message)
    }

    func clearReplacementState(
        for record: OfflineDownloadRecord, removeStaging: Bool
    ) {
        guard let row = replacementRecords.removeValue(forKey: record.downloadID) else { return }
        if removeStaging { removeReplacementStaging(row) }
        modelContext.delete(row)
    }

    func removeReplacementStaging(_ row: DownloadReplacementRecord) {
        guard let stagingID = row.stagingID else { return }
        removeReplacementStagingRoot(stagingID)
        if !FileManager.default.fileExists(atPath: replacementBackupRoot(stagingID).path) {
            cleanupReplacementBackup(stagingID)
        }
    }

    private func removeReplacementStagingRoot(_ stagingID: String) {
        try? FileManager.default.removeItem(at: replacementStagingRoot(stagingID))
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: replacementBaseURL.path),
           entries.isEmpty {
            try? FileManager.default.removeItem(at: replacementBaseURL)
        }
    }

    private func cleanupReplacementBackup(_ stagingID: String) {
        try? FileManager.default.removeItem(at: replacementBackupRoot(stagingID))
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: replacementBaseURL.path),
           entries.isEmpty {
            try? FileManager.default.removeItem(at: replacementBaseURL)
        }
    }

    var replacementBaseURL: URL {
        store.root.appendingPathComponent(".astrid-replacements", isDirectory: true)
    }

    func replacementStagingRoot(_ stagingID: String) -> URL {
        replacementBaseURL.appendingPathComponent("staging-\(stagingID)", isDirectory: true)
    }

    func replacementBackupRoot(_ stagingID: String) -> URL {
        replacementBaseURL.appendingPathComponent("backup-\(stagingID)", isDirectory: true)
    }

    func emitQualityOutcome(
        _ downloadID: String, outcome: String, error: String?,
        quality: String? = nil, bitrateKbps: Int? = nil, maxHeight: Int? = nil
    ) {
        let record = storedRecord(downloadID)
        let row = replacementRecords[downloadID]
        let snapshot = row?.snapshot
        onQualityOutcome?(WebDownloadQualityOutcome(
            schema: WebDownloadQualityOutcome.schemaVersion,
            downloadID: downloadID, title: record?.title ?? "",
            outcome: outcome,
            quality: quality ?? snapshot?.quality ?? row?.quality ?? record?.quality ?? "original",
            qualityBitrateKbps: bitrateKbps ?? snapshot?.qualityBitrateKbps,
            qualityMaxHeight: maxHeight ?? snapshot?.qualityMaxHeight,
            errorMessage: error))
    }
}

private struct ReplacementSwapInterrupted: Error {}

/// Snapshot of the original record fields so a failed save after swapping can
/// restore the record exactly.
private struct ReplacementRecordFields {
    let revision: Int
    let quality: String
    let effectiveQuality: String
    let deliveryFormat: String
    let targetBitrateKbps: Int
    let serverStatus: String
    let fileSize: Int64
    let bytesDownloaded: Int64
    let durationSeconds: Double
    let completedAt: String?
    let mediaFileName: String?
    let manifestVersion: Int
    let hasManifest: Bool
    let phase: OfflineDownloadPhase
    let errorMessage: String?
    let hasReportedCompletion: Bool

    @MainActor
    init(_ record: OfflineDownloadRecord) {
        revision = record.revision
        quality = record.quality
        effectiveQuality = record.effectiveQuality
        deliveryFormat = record.deliveryFormat
        targetBitrateKbps = record.targetBitrateKbps
        serverStatus = record.serverStatus
        fileSize = record.fileSize
        bytesDownloaded = record.bytesDownloaded
        durationSeconds = record.durationSeconds
        completedAt = record.completedAt
        mediaFileName = record.mediaFileName
        manifestVersion = record.manifestVersion
        hasManifest = record.hasManifest
        phase = record.phase
        errorMessage = record.errorMessage
        hasReportedCompletion = record.hasReportedCompletion
    }

    @MainActor
    func restore(to record: OfflineDownloadRecord) {
        record.revision = revision
        record.quality = quality
        record.effectiveQuality = effectiveQuality
        record.deliveryFormat = deliveryFormat
        record.targetBitrateKbps = targetBitrateKbps
        record.serverStatus = serverStatus
        record.fileSize = fileSize
        record.bytesDownloaded = bytesDownloaded
        record.durationSeconds = durationSeconds
        record.completedAt = completedAt
        record.mediaFileName = mediaFileName
        record.manifestVersion = manifestVersion
        record.hasManifest = hasManifest
        record.phase = phase
        record.errorMessage = errorMessage
        record.hasReportedCompletion = hasReportedCompletion
    }
}
