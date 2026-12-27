//
//  DownloadManager+LocalFiles.swift
//  Astrid
//
//  Keeps the download rows and the files they describe in step: confirmed
//  removal, the pause around a folder move, and cleanup of replacement folders
//  no row refers to any more.
//

import Foundation
import SwiftData

@MainActor
extension DownloadManager {
    /// Whether transfers, creations and deletions may touch the library.
    var canChangeFiles: Bool { isStorageAvailable && !isMovingStorage }

    /// Why the library cannot be changed right now.
    var storageBlockMessage: String {
        if isMovingStorage {
            return L10n.string("Your downloads are being moved. Try again when the move finishes.")
        }
        return storageIssue
            ?? L10n.string("The download folder isn't available. Reconnect the drive or choose another folder in Settings.")
    }

    // MARK: - Folder move

    /// Stops new work before the library is copied and lets a running registry
    /// sync settle. A file written or removed after the copy starts would be
    /// lost when the old folder is cleaned up.
    func beginStorageMove() async {
        isMovingStorage = true
        for task in waitTasks.values { task.cancel() }
        waitTasks.removeAll()
        syncAgain = false
        syncTask?.cancel()
        await syncTask?.value
    }

    /// Resumes work, against `root` when the move succeeded.
    func endStorageMove(root: URL?) {
        isMovingStorage = false
        guard !isRetired else { return }
        if let root { updateStoreRoot(root) }
        scheduleWaits()
        startPendingTransfers()
        startReplacementWorkIfNeeded()
        startPreparingPollIfNeeded()
        sync()
    }

    // MARK: - Removal

    /// Removes a download's files and reports whether they are really gone.
    /// Files on a detached drive are not: the row has to stay as a tombstone, or
    /// nothing would remember to delete them when the drive returns.
    func removeLocalFiles(_ downloadID: String) -> Bool {
        guard !isMovingStorage else { return false }
        guard store.isDefaultLocation || FileManager.default.fileExists(atPath: store.root.path) else {
            return false
        }
        return store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
    }

    /// Clears stale local artifacts and queues an explicit re-download of a
    /// missing completed file using the existing server row.
    func prepareRecordForRedownload(_ record: OfflineDownloadRecord) {
        let downloadID = record.downloadID
        cancelTransfer(downloadID)
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        retryAttempts.removeValue(forKey: downloadID)
        _ = removeLocalFiles(downloadID)
        mediaVerificationStamps.removeValue(forKey: downloadID)
        record.bytesDownloaded = 0
        record.mediaFileName = nil
        record.hasManifest = false
        record.manifestVersion = 0
        record.hasReportedCompletion = false
        record.completedAt = nil
        record.phase = record.serverStatus == "preparing" ? .preparing : .waiting
        record.errorMessage = nil
        record.updatedAt = Date()
        setQueuePriority(nil, downloadID: downloadID)
        guard saveContext() else {
            notify()
            return
        }
        notify()
        if record.phase == .preparing {
            startPreparingPollIfNeeded()
        } else {
            startTransfer(downloadID)
        }
    }

    // MARK: - Unreferenced replacement folders

    /// Deletes staging and backup folders left when Astrid quit after a quality
    /// change was saved but before its old copy was removed. The folder is
    /// shared by every server and profile, so all rows are consulted. A backup
    /// that may be the only good copy of a download is kept.
    func removeUnreferencedReplacements() {
        let manager = FileManager.default
        guard canChangeFiles, manager.fileExists(atPath: replacementBaseURL.path) else { return }
        let entries: [URL]
        let referenced: Set<String>
        let downloads: [OfflineDownloadRecord]
        do {
            entries = try manager.contentsOfDirectory(at: replacementBaseURL, includingPropertiesForKeys: nil)
            referenced = Set(try modelContext.fetch(FetchDescriptor<DownloadReplacementRecord>())
                .compactMap(\.stagingID))
            downloads = try modelContext.fetch(FetchDescriptor<OfflineDownloadRecord>())
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.replacementCleanup",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return
        }
        for entry in entries {
            let name = entry.lastPathComponent
            if name.hasPrefix("staging-") {
                guard !referenced.contains(String(name.dropFirst("staging-".count))) else { continue }
            } else if name.hasPrefix("backup-") {
                guard !referenced.contains(String(name.dropFirst("backup-".count))),
                      isSupersededBackup(entry, downloads: downloads) else { continue }
            } else {
                continue
            }
            try? manager.removeItem(at: entry)
        }
    }

    private func isSupersededBackup(_ backup: URL, downloads: [OfflineDownloadRecord]) -> Bool {
        guard let raw = try? Data(contentsOf: backup.appendingPathComponent("manifest.json")),
              let manifest = try? JSONDecoder().decode(DownloadManifest.self, from: raw) else { return false }
        return downloads.filter { $0.downloadID == manifest.downloadID }.allSatisfy { record in
            guard record.isPlayable, let fileName = record.mediaFileName else { return false }
            return FileManager.default.fileExists(atPath: store.mediaURL(
                serverURL: record.serverURL, profileID: record.profileID,
                downloadID: record.downloadID, fileName: fileName).path)
        }
    }
}
