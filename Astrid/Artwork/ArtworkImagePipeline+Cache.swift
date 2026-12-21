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

    func diskHit(
        cacheKey: String,
        resolved: ArtworkURLResolver.Resolved,
        request: ArtworkImageRequest
    ) -> ArtworkImageData? {
        let serverIdentity = request.server?.identity ?? "external"
        let paths = diskPaths(serverIdentity: serverIdentity, resolvedString: resolved.string)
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
            isVector: decoded.isVector, resolvedURL: resolved.url, cache: .diskHit)
        storeMemory(cacheKey: cacheKey, image: image)
        return image
    }

    func storeDisk(
        _ image: ArtworkImageData,
        resolvedString: String,
        request: ArtworkImageRequest
    ) {
        let serverIdentity = request.server?.identity ?? "external"
        let paths = diskPaths(serverIdentity: serverIdentity, resolvedString: resolvedString)
        let directory = paths.data.deletingLastPathComponent()
        let metadata = ArtworkDiskMetadata(
            mimeType: image.mimeType, pixelWidth: image.pixelWidth,
            pixelHeight: image.pixelHeight, isVector: image.isVector,
            byteCount: image.byteCount)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try image.data.write(to: paths.data, options: .atomic)
            try JSONEncoder().encode(metadata).write(to: paths.metadata, options: .atomic)
        } catch {
            // A cache write failure must not fail image delivery.
        }
    }

    /// Clears memory copies (server switch, sign-out). Disk copies remain
    /// isolated by server identity and are never reused for another server.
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
