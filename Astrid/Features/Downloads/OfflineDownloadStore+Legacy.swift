//
//  OfflineDownloadStore+Legacy.swift
//  Astrid
//
//  Migrates managed downloads from the earlier default roots into the current
//  Application Support/Astrid/Downloads store.
//

import Foundation

extension OfflineDownloadStore {
    /// Folders are named after the server address; bring one along when the
    /// address was corrected.
    func adoptDownload(
        fromAddresses addresses: [String], serverURL: String, profileID: String, downloadID: String
    ) {
        for address in addresses where Self.migrateDownloadIfNeeded(
            from: root, sourceServerURL: address, to: self, serverURL: serverURL,
            profileID: profileID, downloadID: downloadID) {
            return
        }
    }

    func migrateLegacyDownloadIfNeeded(serverURL: String, profileID: String, downloadID: String) {
        guard isDefaultLocation else { return }
        for legacyRoot in Self.legacyRoots() where Self.migrateDownloadIfNeeded(
            from: legacyRoot, to: self, serverURL: serverURL,
            profileID: profileID, downloadID: downloadID) {
            return
        }
    }

    /// Copies/moves one managed download from an earlier root when the target
    /// does not already have it. Returns true when a source was found (even if
    /// moving failed, so callers keep the source authoritative).
    @discardableResult
    static func migrateDownloadIfNeeded(
        from legacyRoot: URL, sourceServerURL: String? = nil, to destinationStore: OfflineDownloadStore,
        serverURL: String, profileID: String, downloadID: String
    ) -> Bool {
        let destination = destinationStore.directory(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        guard !FileManager.default.fileExists(atPath: destination.path) else { return false }
        let source = legacyRoot
            .appendingPathComponent(
                Self.key("profile", (sourceServerURL ?? serverURL) + "\u{0}" + profileID), isDirectory: true)
            .appendingPathComponent(Self.key("dl", downloadID), isDirectory: true)
        guard FileManager.default.fileExists(atPath: source.path) else { return false }
        let parent = destination.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try FileManager.default.moveItem(at: source, to: destination)
            let profile = source.deletingLastPathComponent()
            if let remaining = try? FileManager.default.contentsOfDirectory(atPath: profile.path),
               remaining.isEmpty {
                try? FileManager.default.removeItem(at: profile)
            }
        } catch {
            // Keep the source untouched; repair can retry on a later load.
        }
        return true
    }

}
