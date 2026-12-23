//
//  DownloadManager+Storage.swift
//  Astrid
//
//  Detects whether the configured download directory is currently available
//  and writable. A missing external volume or a permission failure must not
//  mark playable records as damaged or missing: repair is skipped until the
//  directory can be reached again.
//

import Foundation

@MainActor
extension DownloadManager {
    /// Ensures the root exists and is readable/writable. Returns false and
    /// records a user-facing issue instead of throwing when a volume is
    /// detached or access was revoked.
    @discardableResult
    func prepareStorageDirectory() -> Bool {
        let root = store.root
        let manager = FileManager.default
        let isDefault = root.standardizedFileURL.path
            == OfflineDownloadStore.defaultRoot.standardizedFileURL.path
        if !manager.fileExists(atPath: root.path) {
            guard isDefault || records.isEmpty else {
                // A custom folder that vanished while downloads exist usually
                // means its external volume is detached or the folder was
                // removed. Do not silently recreate an empty folder and mark
                // existing rows damaged.
                markStorageUnavailable(error: nil, root: root)
                return false
            }
            do {
                try manager.createDirectory(
                    at: root, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            } catch {
                markStorageUnavailable(error: error, root: root)
                return false
            }
        }
        var isDirectory: ObjCBool = false
        let exists = manager.fileExists(atPath: root.path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue,
              manager.isReadableFile(atPath: root.path),
              manager.isWritableFile(atPath: root.path) else {
            markStorageUnavailable(error: nil, root: root)
            return false
        }
        isStorageAvailable = true
        storageIssue = nil
        return true
    }

    private func markStorageUnavailable(error: Error?, root: URL) {
        isStorageAvailable = false
        let nsError = error as NSError?
        let missingPath = !FileManager.default.fileExists(atPath: root.path)
        let permissionError = nsError?.domain == NSCocoaErrorDomain
            && (nsError?.code == NSFileWriteNoPermissionError
                || nsError?.code == NSFileReadNoPermissionError
                || nsError?.code == NSFileWriteVolumeReadOnlyError)
            || (!missingPath && !FileManager.default.isWritableFile(atPath: root.path))
        if permissionError {
            storageIssue = L10n.string(
                "Astrid can't write to the download folder. Check its permissions or choose another folder in Settings.")
        } else {
            storageIssue = L10n.string(
                "The download folder isn't available. Reconnect the drive or choose another folder in Settings.")
        }
    }
}
