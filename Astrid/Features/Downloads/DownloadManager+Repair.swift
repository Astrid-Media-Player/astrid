//
//  DownloadManager+Repair.swift
//  Astrid
//
//  Local library repair: legacy folder migration, partial-byte validation,
//  finalized-file recovery after termination and corrupted-file detection.
//

import Foundation
import SwiftData

@MainActor
extension DownloadManager {
    /// Moves legacy managed downloads into the current default root and marks
    /// a supposedly-ready row whose media file vanished as failed so sync can
    /// restore it or discard it instead of offering a broken offline play.
    /// Only called when the configured storage directory is available, so a
    /// detached drive never turns playable records into failures.
    func repairLocalFiles() throws {
        var changed = false
        for record in records {
            store.migrateLegacyDownloadIfNeeded(
                serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
            if record.isPlayable {
                changed = repairPlayableRecord(record) || changed
            } else {
                changed = repairIncompleteRecord(record) || changed
            }
        }
        if changed {
            try modelContext.save()
        }
    }

    private func repairPlayableRecord(_ record: OfflineDownloadRecord) -> Bool {
        store.removePartialIfPresent(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        guard hasLocalMediaFile(record) else {
            record.phase = .failed
            record.errorMessage = L10n.string("The downloaded file is missing from this Mac.")
            record.updatedAt = Date()
            return true
        }
        let expected = manifestExpectedBytes(record)
        let actual = mediaFileSize(record) ?? 0
        if let expected, expected > 0, actual != expected {
            markDamaged(record, bytes: actual)
            return true
        }
        if let expectedHash = manifestSHA256(record), let fileName = record.mediaFileName {
            let url = store.mediaURL(
                serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
                fileName: fileName)
            if store.sha256Hex(of: url) != expectedHash {
                markDamaged(record, bytes: actual)
                return true
            }
        }
        return false
    }

    private func markDamaged(_ record: OfflineDownloadRecord, bytes: Int64) {
        record.phase = .failed
        record.errorMessage = L10n.string("The downloaded file is damaged. Download it again.")
        record.bytesDownloaded = bytes
        record.updatedAt = Date()
    }

    private func repairIncompleteRecord(_ record: OfflineDownloadRecord) -> Bool {
        var changed = false
        let partial = store.localByteCount(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
            mediaFileName: nil)
        if record.bytesDownloaded != partial {
            record.bytesDownloaded = partial
            changed = true
        }
        if record.phase == .downloading, transferTasks[record.downloadID] == nil {
            record.phase = .waiting
            record.updatedAt = Date()
            changed = true
        }
        if record.hasManifest,
           let finalized = store.finalizedMediaFile(
               serverURL: serverURL, profileID: profileID, downloadID: record.downloadID),
           manifestAllowsFile(record, name: finalized.name, size: finalized.size) {
            record.mediaFileName = finalized.name
            record.bytesDownloaded = finalized.size
            if finalized.size > 0 { record.fileSize = finalized.size }
            record.phase = .ready
            record.hasManifest = true
            record.errorMessage = nil
            record.hasReportedCompletion = false
            record.updatedAt = Date()
            store.removePartialIfPresent(
                serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
            changed = true
        }
        return changed
    }

    private func storedManifest(_ record: OfflineDownloadRecord) -> DownloadManifest? {
        guard let raw = store.readManifest(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID) else {
            return nil
        }
        return try? JSONDecoder().decode(DownloadManifest.self, from: raw)
    }

    private func manifestExpectedBytes(_ record: OfflineDownloadRecord) -> Int64? {
        storedManifest(record)?.integrity.expectedBytes
    }

    private func manifestSHA256(_ record: OfflineDownloadRecord) -> String? {
        store.normalizedSHA256(storedManifest(record)?.integrity.mediaFileHash)
    }

    private func manifestAllowsFile(
        _ record: OfflineDownloadRecord, name: String, size: Int64
    ) -> Bool {
        if let expected = manifestExpectedBytes(record), expected > 0, size != expected {
            return false
        }
        guard let expectedHash = manifestSHA256(record) else { return true }
        let url = store.mediaURL(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
            fileName: name)
        return store.sha256Hex(of: url) == expectedHash
    }

    private func mediaFileSize(_ record: OfflineDownloadRecord) -> Int64? {
        guard let fileName = record.mediaFileName else { return nil }
        let url = store.mediaURL(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
            fileName: fileName)
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return size.map { Int64(max(0, $0)) }
    }

}
