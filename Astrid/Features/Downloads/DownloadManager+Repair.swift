//
//  DownloadManager+Repair.swift
//  Astrid
//
//  Local library reconciliation: legacy folder migration, partial-byte
//  validation, finalized-file recovery after termination, missing-file
//  detection and corrupted-file detection. Only cheap filesystem checks run on
//  each reconciliation; content hashes are cached against file metadata so an
//  unchanged file does not get re-read on every refresh.
//

import Foundation
import SwiftData

/// Identifies an already-verified media file without reading its contents
/// again. A manual edit changes size or modification date and re-verifies.
nonisolated struct MediaFileStamp: Equatable, Sendable {
    let fileName: String
    let size: Int64
    let modifiedAt: Date?
}

@MainActor
extension DownloadManager {
    /// Moves legacy managed downloads into the current default root and
    /// reconciles persisted rows with the filesystem:
    /// - ready/orphaned rows whose media vanished become `.missing` and are
    ///   never auto-revived by sync;
    /// - existing missing rows return to ready if the valid file reappears;
    /// - interrupted downloads keep their resumable waiting state;
    /// - size/hash mismatches become `.failed` (damaged).
    /// Only called when the configured storage directory is available, so a
    /// detached drive never turns playable records into missing/failed ones.
    /// Returns false when the repaired rows could not be saved.
    func repairLocalFiles() -> Bool {
        var changed = false
        for record in records {
            if !isMovingStorage {
                store.adoptDownload(
                    fromAddresses: previousServerURLs, serverURL: serverURL, profileID: profileID,
                    downloadID: record.downloadID)
            }
            store.migrateLegacyDownloadIfNeeded(
                serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
            if record.episodeID != nil || record.kind == "episode",
               let manifest = storedManifest(record) {
                if applyManifestMetadata(manifest, to: record) {
                    record.updatedAt = Date()
                    changed = true
                }
            }
            if record.isPlayable {
                changed = repairPlayableRecord(record) || changed
            } else if record.phase == .missing {
                changed = repairMissingRecord(record) || changed
            } else if record.phase == .failed,
                      record.hasManifest, record.mediaFileName != nil,
                      !hasLocalMediaFile(record) {
                // Migrate a missing-file row written by older builds, which
                // saved it as `.failed` and then let sync re-download it.
                markMissing(record)
                changed = true
            } else {
                changed = repairIncompleteRecord(record) || changed
            }
        }
        return changed ? saveContext() : true
    }

    /// A file that cannot be read right now has not been proven damaged.
    private func recordUnverifiedMedia() {
        AstridPersistenceDiagnostics.recordReadFailure(
            DownloadFileTransferError.localFile, operation: "downloads.verifyMedia")
    }

    private func repairPlayableRecord(_ record: OfflineDownloadRecord) -> Bool {
        store.removePartialIfPresent(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        guard hasLocalMediaFile(record) else {
            markMissing(record)
            return true
        }
        let expected = manifestExpectedBytes(record)
        guard let actual = mediaFileSize(record) else {
            recordUnverifiedMedia()
            return false
        }
        if let expected, expected > 0, actual != expected {
            markDamaged(record, bytes: actual)
            return true
        }
        if let expectedHash = manifestSHA256(record), let fileName = record.mediaFileName {
            let url = store.mediaURL(
                serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
                fileName: fileName)
            let stamp = MediaFileStamp(
                fileName: fileName, size: actual, modifiedAt: modificationDate(of: url))
            if mediaVerificationStamps[record.downloadID] != stamp {
                guard let hash = store.sha256Hex(of: url) else {
                    recordUnverifiedMedia()
                    return false
                }
                guard hash == expectedHash else {
                    markDamaged(record, bytes: actual)
                    return true
                }
                mediaVerificationStamps[record.downloadID] = stamp
            }
        }
        return false
    }

    /// Restores a missing row when its original file reappears (for example
    /// after a volume reconnect or manual restore); otherwise leaves it
    /// missing without scheduling any transfer.
    private func repairMissingRecord(_ record: OfflineDownloadRecord) -> Bool {
        guard hasLocalMediaFile(record) else { return false }
        let expected = manifestExpectedBytes(record)
        guard let actual = mediaFileSize(record) else { return false }
        if let expected, expected > 0, actual != expected {
            markDamaged(record, bytes: actual)
            return true
        }
        if let expectedHash = manifestSHA256(record), let fileName = record.mediaFileName {
            let url = store.mediaURL(
                serverURL: serverURL, profileID: profileID, downloadID: record.downloadID,
                fileName: fileName)
            guard let hash = store.sha256Hex(of: url) else {
                recordUnverifiedMedia()
                return false
            }
            guard hash == expectedHash else {
                markDamaged(record, bytes: actual)
                return true
            }
            mediaVerificationStamps[record.downloadID] = MediaFileStamp(
                fileName: fileName, size: actual, modifiedAt: modificationDate(of: url))
        }
        record.phase = .ready
        record.errorMessage = nil
        record.bytesDownloaded = actual
        if actual > 0 { record.fileSize = actual }
        record.updatedAt = Date()
        return true
    }

    private func markMissing(_ record: OfflineDownloadRecord) {
        cancelTransfer(record.downloadID)
        mediaVerificationStamps.removeValue(forKey: record.downloadID)
        record.phase = .missing
        record.bytesDownloaded = 0
        record.errorMessage = L10n.string(
            "The downloaded file was removed from this Mac. Download it again to watch offline.")
        record.updatedAt = Date()
    }

    private func markDamaged(_ record: OfflineDownloadRecord, bytes: Int64) {
        mediaVerificationStamps.removeValue(forKey: record.downloadID)
        record.phase = .failed
        record.errorMessage = L10n.string("The downloaded file is damaged. Download it again.")
        record.bytesDownloaded = bytes
        record.updatedAt = Date()
    }

    private func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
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

    /// Only a unique match to a surviving movie can change the catalog ID.
    /// Keep both local bundles and their download IDs independent.
    func recoverMergedMovies(listed: Set<String>) {
        guard isStorageAvailable else { return }
        let movies = records.filter {
            $0.isPlayable && $0.kind == "movie" && !$0.pendingDelete && $0.serverStatus != "revoked"
        }
        let orphans = movies.filter { $0.phase == .orphaned && !listed.contains($0.downloadID) }
        guard !orphans.isEmpty else { return }
        let survivors = movies.compactMap { record -> (String, DownloadStableIdentity)? in
            guard listed.contains(record.downloadID), !record.contentID.isEmpty,
                  let identity = movieIdentity(record) else { return nil }
            return (record.contentID, identity)
        }
        for orphan in orphans {
            guard let identity = movieIdentity(orphan) else { continue }
            let matches = Set(survivors.compactMap { identity.matchesMovie($0.1) ? $0.0 : nil })
            if matches.count == 1, let id = matches.first { orphan.contentID = id }
        }
    }

    private func movieIdentity(_ record: OfflineDownloadRecord) -> DownloadStableIdentity? {
        guard let manifest = storedManifest(record), manifest.downloadID == record.downloadID,
              manifest.revision == record.revision else { return nil }
        return manifest.stableIdentity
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
