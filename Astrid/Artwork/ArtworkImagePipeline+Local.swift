//
//  ArtworkImagePipeline+Local.swift
//  Astrid
//
//  Cached artwork bundled with a completed download. These reads never use
//  URLSession: the file is validated and decoded with the same image rules as
//  network responses, then kept in the memory cache.
//

import Foundation

extension ArtworkImagePipeline {
    func loadLocalFile(
        _ fileURL: URL, request: ArtworkImageRequest, started: ContinuousClock.Instant
    ) async throws -> ArtworkImageData {
        guard fileURL.isFileURL else {
            throw ArtworkImageError.resolution(.invalidURL)
        }
        let standardized = fileURL.standardizedFileURL
        let cacheKey = "local|\(request.kind.rawValue)|\(standardized.path)"
        if let hit = memoryHit(cacheKey) {
            return hit
        }
        let data: Data
        do {
            data = try Data(contentsOf: standardized, options: [.mappedIfSafe])
        } catch {
            throw ArtworkImageError.localFileUnavailable
        }
        guard data.count <= Self.maximumBytes else {
            throw ArtworkImageError.tooLarge(data.count)
        }
        guard !data.isEmpty else {
            throw ArtworkImageError.emptyResponse
        }
        guard let decoded = ArtworkImageDecoder.validate(data, responseMimeType: nil) else {
            throw ArtworkImageError.decodingFailed
        }
        let image = ArtworkImageData(
            data: data, mimeType: decoded.mimeType,
            pixelWidth: decoded.pixelWidth, pixelHeight: decoded.pixelHeight,
            isVector: decoded.isVector, resolvedURL: standardized, cache: .miss)
        storeMemory(cacheKey: cacheKey, image: image)
        recordLocalSuccess(image: image, request: request, started: started)
        return image
    }

    private func recordLocalSuccess(
        image: ArtworkImageData, request: ArtworkImageRequest, started: ContinuousClock.Instant
    ) {
        diagnostics.recordArtwork(
            artwork: SiloDiagnosticArtwork(
                kind: request.kind.rawValue, mediaID: request.mediaID,
                originalURL: nil, resolvedURL: nil, serverOrigin: nil,
                cache: "local", dispatched: false, completed: true, redirects: nil,
                mimeType: image.mimeType, byteCount: image.byteCount, error: nil),
            kind: .success, durationMilliseconds: elapsed(since: started),
            operationName: "artwork.local", context: nil)
    }
}
