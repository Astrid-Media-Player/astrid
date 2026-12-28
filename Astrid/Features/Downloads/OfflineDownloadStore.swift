//
//  OfflineDownloadStore.swift
//  Astrid
//
//  The on-disk layout for offline downloads. The default root lives in the
//  app's Application Support directory (resolved through FileManager so the
//  sandbox container is respected); users may choose another folder in
//  Settings, including an external volume:
//
//    Application Support/Astrid/Downloads/<profile-key>/<download-key>/
//      manifest.json
//      <Title (Year)>.<ext> or <Series - S01E02 - Episode>.<ext>
//      artwork/{poster,backdrop,logo,series_poster}
//      subtitles/<ref-key>.<format>
//
//  The opaque keys keep server ids from escaping the folder or colliding,
//  while the media file keeps the human-readable title Finder expects.
//
//  Profiles and downloads are keyed by a stable hash, so opaque server ids can
//  never escape the directory or collide on disk.
//

import CryptoKit
import Foundation

nonisolated struct OfflineDownloadStore: Sendable {
    let root: URL

    init(root: URL = OfflineDownloadStore.defaultRoot) {
        self.root = root
    }

    static var applicationSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSSearchPathForDirectoriesInDomains(
                .applicationSupportDirectory, .userDomainMask, true
            ).first ?? NSHomeDirectory(), isDirectory: true)
        return base.appendingPathComponent("Astrid", isDirectory: true)
    }

    /// The default managed library root inside Application Support.
    static var defaultRoot: URL {
        applicationSupportRoot.appendingPathComponent("Downloads", isDirectory: true)
    }

    /// Earlier locations whose managed downloads are migrated into the current
    /// default root. `previousDefaultRoot` is the former Downloads/Astrid
    /// location; `legacyRoot` was the even earlier hidden Application Support
    /// layout. Unknown files in those folders are never moved or deleted.
    static var previousDefaultRoot: URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSSearchPathForDirectoriesInDomains(
                .downloadsDirectory, .userDomainMask, true
            ).first ?? NSHomeDirectory(), isDirectory: true)
        return downloads.appendingPathComponent("Astrid", isDirectory: true)
    }

    static var legacyRoot: URL {
        applicationSupportRoot.appendingPathComponent("OfflineDownloads", isDirectory: true)
    }

    /// Every build sees the same Downloads folder, so only the released app may
    /// move files out of it.
    static func legacyRoots(for identity: AppIdentity = .current) -> [URL] {
        identity.isProduction ? [previousDefaultRoot, legacyRoot] : [legacyRoot]
    }

    var isDefaultLocation: Bool {
        root.standardizedFileURL.path == Self.defaultRoot.standardizedFileURL.path
    }

    /// Moves one download directory from an earlier root into the current
    /// default root when no copy exists there yet. Only managed hash
    /// directories are touched; unknown files in the old folders remain.
    func profileDirectory(serverURL: String, profileID: String) -> URL {
        root.appendingPathComponent(Self.key("profile", serverURL + "\u{0}" + profileID), isDirectory: true)
    }

    func directory(serverURL: String, profileID: String, downloadID: String) -> URL {
        profileDirectory(serverURL: serverURL, profileID: profileID)
            .appendingPathComponent(Self.key("dl", downloadID), isDirectory: true)
    }

    func manifestURL(serverURL: String, profileID: String, downloadID: String) -> URL {
        directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
            .appendingPathComponent("manifest.json", isDirectory: false)
    }

    func partialURL(serverURL: String, profileID: String, downloadID: String) -> URL {
        directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
            .appendingPathComponent("media.partial", isDirectory: false)
    }

    func mediaURL(
        serverURL: String, profileID: String, downloadID: String, fileName: String
    ) -> URL {
        directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    func mediaFileName(extension fileExtension: String?) -> String {
        let clean = (fileExtension ?? "")
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return clean.isEmpty ? "media.bin" : "media.\(clean)"
    }

    /// A Finder-friendly media file name derived from the offline manifest:
    /// `Title (Year).ext`, or `Series - S01E02 - Episode.ext`. Path
    /// separators and control characters are removed, and the stem is bounded.
    func friendlyMediaFileName(
        manifest: DownloadManifest, fileExtension: String?, fallback: String
    ) -> String {
        let cleanExtension = (fileExtension ?? manifest.container)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        let ext = cleanExtension.isEmpty ? "bin" : cleanExtension
        let stem: String
        if manifest.type == "episode" || manifest.episodeID != nil {
            var parts: [String] = []
            let series = manifest.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !series.isEmpty {
                parts.append(series)
            } else if !manifest.title.isEmpty {
                parts.append(manifest.title)
            }
            if let season = manifest.seasonNumber, let episode = manifest.episodeNumber {
                parts.append(String(format: "S%02dE%02d", season, episode))
            }
            if !manifest.title.isEmpty, manifest.title != series {
                parts.append(manifest.title)
            }
            stem = parts.joined(separator: " - ")
        } else {
            let year = manifest.year.map { " (\($0))" } ?? ""
            stem = manifest.title.isEmpty ? manifest.downloadID : manifest.title + year
        }
        let cleaned = Self.sanitizedFileStem(stem)
        return "\(cleaned.isEmpty ? Self.sanitizedFileStem(fallback) : cleaned).\(ext)"
    }

    private static func sanitizedFileStem(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let collapsed = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        // Volumes limit a name to 255 decomposed UTF-16 units, so accented and
        // Korean titles take more room than their character count suggests.
        var stem = String(trimmed.prefix(140))
        while stem.decomposedStringWithCanonicalMapping.utf16.count > 240 { stem.removeLast() }
        return stem
    }

    func readAsset(
        kind: String, serverURL: String, profileID: String, downloadID: String
    ) -> Data? {
        try? Data(contentsOf: assetFileURL(
            kind: kind, serverURL: serverURL, profileID: profileID, downloadID: downloadID))
    }

    func ensureDirectory(serverURL: String, profileID: String, downloadID: String) throws {
        try FileManager.default.createDirectory(
            at: directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        excludeFromBackups(serverURL: serverURL, profileID: profileID)
    }

    /// Keeps downloads out of Time Machine: they are large, and Silo still has
    /// them. Only the folder Astrid manages is marked, never one the viewer chose.
    func excludeFromBackups(serverURL: String, profileID: String) {
        var directory = profileDirectory(serverURL: serverURL, profileID: profileID)
        guard let current = try? directory.resourceValues(forKeys: [.isExcludedFromBackupKey]),
              current.isExcludedFromBackup != true else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
    }

    func writeManifest(_ data: Data, serverURL: String, profileID: String, downloadID: String) throws {
        try ensureDirectory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        let url = manifestURL(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        try data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func readManifest(serverURL: String, profileID: String, downloadID: String) -> Data? {
        try? Data(contentsOf: manifestURL(serverURL: serverURL, profileID: profileID, downloadID: downloadID))
    }

    func hasManifest(serverURL: String, profileID: String, downloadID: String) -> Bool {
        FileManager.default.fileExists(
            atPath: manifestURL(serverURL: serverURL, profileID: profileID, downloadID: downloadID).path)
    }

    /// Free space on the volume that holds the download library, when the
    /// filesystem can report it. Uses the "important usage" figure macOS
    /// provides for user-initiated downloads, falling back to raw capacity.
    func availableCapacityBytes() -> Int64? {
        let manager = FileManager.default
        let probe = manager.fileExists(atPath: root.path)
            ? root
            : root.deletingLastPathComponent()
        guard let values = try? probe.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ]) else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
            return Int64(important)
        }
        if let available = values.volumeAvailableCapacity, available >= 0 {
            return Int64(available)
        }
        return nil
    }

    func removePartialIfPresent(serverURL: String, profileID: String, downloadID: String) {
        try? FileManager.default.removeItem(
            at: partialURL(serverURL: serverURL, profileID: profileID, downloadID: downloadID))
    }

    func partialByteCount(serverURL: String, profileID: String, downloadID: String) -> Int64 {
        let partial = partialURL(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        let size = (try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Int64(max(0, size))
    }

    /// A top-level regular file in a download directory (not the manifest,
    /// partial file, artwork or subtitles), used to recover a finalized media
    /// file after a crash between moving it and saving SwiftData.
    func finalizedMediaFile(serverURL: String, profileID: String, downloadID: String) -> (name: String, size: Int64)? {
        let directory = directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return nil }
        for url in items {
            let name = url.lastPathComponent
            guard !name.hasPrefix("."), name != "manifest.json", name != "media.partial" else { continue }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            return (name, Int64(max(0, values.fileSize ?? 0)))
        }
        return nil
    }

    func localByteCount(
        serverURL: String, profileID: String, downloadID: String, mediaFileName: String?
    ) -> Int64 {
        let manager = FileManager.default
        if let mediaFileName {
            let final = mediaURL(
                serverURL: serverURL, profileID: profileID, downloadID: downloadID, fileName: mediaFileName)
            if let size = try? final.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                return Int64(size)
            }
        }
        let partial = partialURL(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        return Int64((try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    func finalizeMedia(
        serverURL: String, profileID: String, downloadID: String, fileName: String
    ) throws {
        let manager = FileManager.default
        let partial = partialURL(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        let final = mediaURL(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID, fileName: fileName)
        if manager.fileExists(atPath: final.path) {
            try manager.removeItem(at: final)
        }
        try manager.moveItem(at: partial, to: final)
    }

    func assetFileURL(
        kind: String, serverURL: String, profileID: String, downloadID: String
    ) -> URL {
        directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
            .appendingPathComponent("artwork", isDirectory: true)
            .appendingPathComponent(kind, isDirectory: false)
    }

    func writeAsset(
        kind: String, data: Data, serverURL: String, profileID: String, downloadID: String
    ) throws {
        let url = assetFileURL(
            kind: kind, serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
    }

    func subtitleFileName(for subtitle: DownloadManifestSubtitle) -> String {
        let format = subtitle.format.lowercased().filter { $0.isLetter || $0.isNumber }
        let ext = format.isEmpty ? "sub" : format
        return "\(Self.hash(subtitle.fetchURL)).\(ext)"
    }

    func subtitleFileURL(
        for subtitle: DownloadManifestSubtitle, serverURL: String, profileID: String, downloadID: String
    ) -> URL {
        directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
            .appendingPathComponent("subtitles", isDirectory: true)
            .appendingPathComponent(subtitleFileName(for: subtitle), isDirectory: false)
    }

    func writeSubtitle(
        _ subtitle: DownloadManifestSubtitle, data: Data,
        serverURL: String, profileID: String, downloadID: String
    ) throws {
        let url = subtitleFileURL(
            for: subtitle, serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
    }

    /// Removes a download's directory and every asset in it. Missing files are
    /// not an error: deletion is idempotent. Returns whether nothing is left.
    func removeDownload(serverURL: String, profileID: String, downloadID: String) -> Bool {
        let profile = profileDirectory(serverURL: serverURL, profileID: profileID).standardizedFileURL
        let url = directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
            .standardizedFileURL
        // The directory keys are hashes, but keep a path-containment guard so
        // cleanup can only ever remove one managed download directory.
        guard url.path.hasPrefix(profile.path + "/") else { return false }
        try? FileManager.default.removeItem(at: url)
        return !FileManager.default.fileExists(atPath: url.path)
    }

    /// A manifest hash is verified when it is a recognizable SHA-256 value
    /// (64 hex characters, optionally prefixed with `sha256:`). Other scanner
    /// hash formats stay opaque instead of producing false corruption errors.
    func normalizedSHA256(_ hash: String?) -> String? {
        guard var value = hash?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !value.isEmpty else { return nil }
        for prefix in ["sha256:", "sha-256:", "sha256="] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        guard value.count == 64, value.allSatisfy(\.isHexDigit) else { return nil }
        return value
    }

    /// Streams a file through SHA-256 so large media never loads into memory.
    func sha256Hex(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } catch {
            return nil
        }
        return hasher.finalize().hexString
    }

    /// Bytes of one recognised download directory. Files or folders the app
    /// does not recognise elsewhere under the root are ignored, so dropping
    /// something into the managed root never changes the library or its
    /// reported storage, and it is never deleted by sync or cancellation.
    func downloadByteCount(serverURL: String, profileID: String, downloadID: String) -> Int64 {
        let directory = directory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }

    static func key(_ prefix: String, _ value: String) -> String {
        "\(prefix)-\(hash(value))"
    }

    static func hash(_ value: String) -> String {
        String(SHA256.hash(data: Data(value.utf8)).hexString.prefix(24))
    }
}
