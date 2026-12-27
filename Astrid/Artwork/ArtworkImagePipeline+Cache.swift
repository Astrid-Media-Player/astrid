//
//  ArtworkImagePipeline+Cache.swift
//  Astrid
//
//  Per-server memory and disk caches for the shared image pipeline. Disk
//  directories are named by the server origin and reverse-proxy prefix, so a
//  response cached for one saved server can never be reused for another.
//

import CryptoKit
import Foundation

private nonisolated struct ArtworkCacheFile {
    let url: URL
    let bytes: Int
    let modified: Date
}

extension ArtworkImagePipeline {
    func memoryHit(_ key: String) -> ArtworkImageData? {
        guard let entry = memory[key] else { return nil }
        accessCounter &+= 1
        memory[key] = ArtworkMemoryEntry(image: entry.image, lastUse: accessCounter)
        return entry.image.withCache(.memoryHit)
    }

    func storeMemory(cacheKey: String, image: ArtworkImageData) {
        let base = image.withCache(.miss)
        guard base.byteCount <= Self.memoryLimitBytes else { return }
        if let existing = memory[cacheKey] {
            memoryBytes -= existing.image.byteCount
        }
        memoryBytes += base.byteCount
        accessCounter &+= 1
        memory[cacheKey] = ArtworkMemoryEntry(image: base, lastUse: accessCounter)
        while memoryBytes > Self.memoryLimitBytes,
              let oldest = memory.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            memory.removeValue(forKey: oldest.key)
            memoryBytes -= oldest.value.image.byteCount
        }
    }

    private func diskDirectory(serverIdentity: String) -> URL {
        cacheRoot.appending(path: Self.sha256(serverIdentity), directoryHint: .isDirectory)
    }

    private func diskPaths(
        serverIdentity: String, resolvedString: String
    ) -> (data: URL, metadata: URL) {
        let directory = diskDirectory(serverIdentity: serverIdentity)
        let digest = Self.sha256(resolvedString)
        return (
            directory.appending(path: "\(digest).image"),
            directory.appending(path: "\(digest).json")
        )
    }

    func diskHit(_ state: ArtworkFetchState) -> ArtworkImageData? {
        let paths = diskPaths(serverIdentity: state.serverIdentity, resolvedString: state.cacheReference)
        guard let data = try? Data(contentsOf: paths.data),
              let metadataData = try? Data(contentsOf: paths.metadata),
              let metadata = try? JSONDecoder().decode(ArtworkDiskMetadata.self, from: metadataData),
              metadata.byteCount == data.count,
              let decoded = ArtworkImageDecoder.validate(data, responseMimeType: metadata.mimeType)
        else {
            try? FileManager.default.removeItem(at: paths.data)
            try? FileManager.default.removeItem(at: paths.metadata)
            return nil
        }
        let image = ArtworkImageData(
            data: data, mimeType: decoded.mimeType,
            pixelWidth: decoded.pixelWidth ?? metadata.pixelWidth,
            pixelHeight: decoded.pixelHeight ?? metadata.pixelHeight,
            isVector: decoded.isVector, resolvedURL: state.resolved.url, cache: .diskHit, etag: metadata.etag)
        storeMemory(cacheKey: state.cacheKey, image: image)
        return image
    }

    func storeDisk(_ image: ArtworkImageData, state: ArtworkFetchState) {
        let paths = diskPaths(serverIdentity: state.serverIdentity, resolvedString: state.cacheReference)
        let directory = paths.data.deletingLastPathComponent()
        let metadata = ArtworkDiskMetadata(
            mimeType: image.mimeType, pixelWidth: image.pixelWidth,
            pixelHeight: image.pixelHeight, isVector: image.isVector,
            byteCount: image.byteCount, etag: image.etag)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try image.data.write(to: paths.data, options: .atomic)
            try JSONEncoder().encode(metadata).write(to: paths.metadata, options: .atomic)
        } catch {
            // A cache write failure must not fail image delivery.
            return
        }
        // Replacing a copy counts it twice, which only brings the next exact
        // measurement forward.
        diskBytes = diskBytes.map { $0 + image.byteCount }
        if (diskBytes ?? .max) > diskLimitBytes { trimDisk() }
    }

    /// Measures the cache and, over the limit, deletes the oldest copies until
    /// a fifth of it is free, so a full cache is not trimmed on every write.
    private func trimDisk() {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: cacheRoot, includingPropertiesForKeys: Array(keys)) else { return }
        var files: [ArtworkCacheFile] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            files.append(ArtworkCacheFile(
                url: url, bytes: values.fileSize ?? 0,
                modified: values.contentModificationDate ?? .distantPast))
        }
        var total = files.reduce(0) { $0 + $1.bytes }
        if total > diskLimitBytes {
            for file in files.sorted(by: { $0.modified < $1.modified }) where total > diskLimitBytes / 5 * 4 {
                guard (try? FileManager.default.removeItem(at: file.url)) != nil else { continue }
                total -= file.bytes
            }
        }
        diskBytes = total
    }

    /// Forgets everything fetched from one server, on sign-out and when the
    /// server is forgotten. Its artwork includes the household's own photos.
    func removeCache(forServer baseURL: URL) {
        let identity = ArtworkURLResolver.serverIdentity(for: baseURL)
        for (key, request) in pending where key.hasPrefix(identity + "|") {
            request.task.cancel()
            pending[key] = nil
        }
        for (key, entry) in memory where key.hasPrefix(identity + "|") {
            memory[key] = nil
            memoryBytes -= entry.image.byteCount
        }
        try? FileManager.default.removeItem(at: diskDirectory(serverIdentity: identity))
        diskBytes = nil
    }

    /// Clears memory copies. Disk copies remain isolated by server identity
    /// and are never reused for another server.
    func clearMemoryCache() {
        memory.removeAll()
        memoryBytes = 0
    }

    /// Removes the pipeline's disk cache root (tests and explicit cleanup).
    func removeCachedFiles() {
        try? FileManager.default.removeItem(at: cacheRoot)
    }

    static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
