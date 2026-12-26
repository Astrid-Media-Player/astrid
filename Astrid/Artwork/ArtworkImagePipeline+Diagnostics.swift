//
//  ArtworkImagePipeline+Diagnostics.swift
//  Astrid
//
//  Diagnostics records for artwork delivery. Every URL is redacted before it
//  reaches the shared diagnostics store; errors carry only safe codes.
//

import Foundation

extension ArtworkImagePipeline {
    func recordResolutionFailure(
        _ error: ArtworkURLError,
        raw: String,
        request: ArtworkImageRequest,
        started: ContinuousClock.Instant
    ) {
        let artwork = SiloDiagnosticArtwork(
            kind: request.kind.rawValue,
            mediaID: request.mediaID,
            originalURL: ArtworkDiagnostics.redactedURL(raw),
            resolvedURL: nil,
            serverOrigin: request.server?.origin,
            cache: nil,
            dispatched: false,
            completed: true,
            redirects: nil,
            mimeType: nil,
            byteCount: nil,
            error: error.code
        )
        diagnostics.recordArtwork(
            artwork: artwork, kind: .resolutionFailure,
            failure: ArtworkDiagnostics.resolutionFailure(error: error),
            durationMilliseconds: elapsed(since: started),
            operationName: "artwork.resolve",
            context: request.server.map {
                SiloDiagnosticContext(baseURL: $0.baseURL, client: "artwork")
            })
    }

    func recordCacheHit(
        _ image: ArtworkImageData,
        raw: String,
        resolved: String,
        request: ArtworkImageRequest,
        started: ContinuousClock.Instant
    ) {
        let artwork = SiloDiagnosticArtwork(
            kind: request.kind.rawValue,
            mediaID: request.mediaID,
            originalURL: ArtworkDiagnostics.redactedURL(raw),
            resolvedURL: ArtworkDiagnostics.redactedURL(resolved),
            serverOrigin: request.server?.origin,
            cache: image.cache.rawValue,
            dispatched: false,
            completed: true,
            redirects: nil,
            mimeType: image.mimeType,
            byteCount: image.byteCount,
            error: nil
        )
        diagnostics.recordArtwork(
            artwork: artwork, kind: .success,
            durationMilliseconds: elapsed(since: started),
            context: request.server.map {
                SiloDiagnosticContext(baseURL: $0.baseURL, client: "artwork")
            })
    }

    func recordSuccess(
        image: ArtworkImageData?, http: HTTPURLResponse, state: ArtworkFetchState
    ) {
        guard let image else { return }
        let artwork = SiloDiagnosticArtwork(
            kind: state.request.kind.rawValue,
            mediaID: state.request.mediaID,
            originalURL: ArtworkDiagnostics.redactedURL(state.raw),
            resolvedURL: ArtworkDiagnostics.redactedURL(state.resolved.string),
            serverOrigin: state.request.server?.origin,
            cache: image.cache.rawValue,
            dispatched: true,
            completed: true,
            redirects: state.redirects.isEmpty ? nil : ArtworkDiagnostics.redactedURLs(state.redirects),
            mimeType: image.mimeType,
            byteCount: image.byteCount,
            error: nil
        )
        diagnostics.recordArtwork(
            artwork: artwork, kind: .success, httpStatus: http.statusCode,
            durationMilliseconds: elapsed(since: state.started),
            context: diagnosticContext(state: state))
    }

    func recordTransportFailure(
        _ error: URLError, state: ArtworkFetchState, status: Int?, cache: String?
    ) {
        let failure = ArtworkDiagnostics.transportFailure(error: error, status: status)
        let artwork = SiloDiagnosticArtwork(
            kind: state.request.kind.rawValue,
            mediaID: state.request.mediaID,
            originalURL: ArtworkDiagnostics.redactedURL(state.raw),
            resolvedURL: ArtworkDiagnostics.redactedURL(state.resolved.string),
            serverOrigin: state.request.server?.origin,
            cache: cache,
            dispatched: true,
            completed: true,
            redirects: state.redirects.isEmpty ? nil : ArtworkDiagnostics.redactedURLs(state.redirects),
            mimeType: nil,
            byteCount: nil,
            error: error.code == .cancelled ? "cancelled" : ArtworkDiagnostics.transportErrorCode(error)
        )
        diagnostics.recordArtwork(
            artwork: artwork, kind: .transportFailure, failure: failure,
            durationMilliseconds: elapsed(since: state.started),
            context: diagnosticContext(state: state))
    }

    func recordHTTPStatusFailure(
        status: Int, data: Data, mimeType: String?, state: ArtworkFetchState
    ) {
        let artwork = SiloDiagnosticArtwork(
            kind: state.request.kind.rawValue,
            mediaID: state.request.mediaID,
            originalURL: ArtworkDiagnostics.redactedURL(state.raw),
            resolvedURL: ArtworkDiagnostics.redactedURL(state.resolved.string),
            serverOrigin: state.request.server?.origin,
            cache: "miss",
            dispatched: true,
            completed: true,
            redirects: state.redirects.isEmpty ? nil : ArtworkDiagnostics.redactedURLs(state.redirects),
            mimeType: mimeType,
            byteCount: data.count,
            error: ArtworkDiagnostics.httpStatusError(status)
        )
        diagnostics.recordArtwork(
            artwork: artwork, kind: .httpFailure, httpStatus: status,
            failure: ArtworkDiagnostics.httpFailure(status: status),
            durationMilliseconds: elapsed(since: state.started),
            context: diagnosticContext(state: state))
    }

    func recordDecodingFailure(
        status: Int,
        mimeType: String?,
        bytes: Int,
        error: ArtworkImageError,
        state: ArtworkFetchState
    ) {
        let artwork = SiloDiagnosticArtwork(
            kind: state.request.kind.rawValue,
            mediaID: state.request.mediaID,
            originalURL: ArtworkDiagnostics.redactedURL(state.raw),
            resolvedURL: ArtworkDiagnostics.redactedURL(state.resolved.string),
            serverOrigin: state.request.server?.origin,
            cache: "miss",
            dispatched: true,
            completed: true,
            redirects: state.redirects.isEmpty ? nil : ArtworkDiagnostics.redactedURLs(state.redirects),
            mimeType: mimeType,
            byteCount: bytes,
            error: error.diagnosticCode
        )
        diagnostics.recordArtwork(
            artwork: artwork, kind: .decodingFailure, httpStatus: status,
            failure: ArtworkDiagnostics.decodingFailure(
                status: status, detail: "image could not be decoded (\(error.diagnosticCode))"),
            durationMilliseconds: elapsed(since: state.started),
            context: diagnosticContext(state: state))
    }

    private func diagnosticContext(state: ArtworkFetchState) -> SiloDiagnosticContext {
        SiloDiagnosticContext(
            baseURL: state.request.server?.baseURL ?? state.resolved.url,
            profileID: state.request.server?.profileID,
            hasAccessToken: state.credentials.hasAccessToken,
            hasProfileToken: state.credentials.hasProfileToken,
            client: "artwork"
        )
    }

    func elapsed(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: ContinuousClock.now)
        let milliseconds = duration.components.seconds * 1000
            + duration.components.attoseconds / 1_000_000_000_000_000
        return max(0, Int(milliseconds))
    }
}
