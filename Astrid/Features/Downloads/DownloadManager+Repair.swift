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
    /// Moves old Application Support downloads into Downloads/Astrid and marks
    /// a supposedly-ready row whose media file vanished as failed so sync can
    /// restore it or discard it instead of offering a broken offline play.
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
            record.phase = .failed
            record.errorMessage = L10n.string("The downloaded file is damaged. Download it again.")
            record.bytesDownloaded = actual
            record.updatedAt = Date()
            return true
        }
        return false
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
           manifestAllowsSize(record, size: finalized.size) {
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

    private func manifestExpectedBytes(_ record: OfflineDownloadRecord) -> Int64? {
        guard let raw = store.readManifest(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID),
            let manifest = try? JSONDecoder().decode(DownloadManifest.self, from: raw) else {
            return nil
        }
        return manifest.integrity.expectedBytes
    }

    private func manifestAllowsSize(_ record: OfflineDownloadRecord, size: Int64) -> Bool {
        guard let expected = manifestExpectedBytes(record), expected > 0 else { return true }
        return size == expected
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
