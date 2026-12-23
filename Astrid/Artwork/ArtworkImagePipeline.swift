//
//  ArtworkImagePipeline.swift
//  Astrid
//
//  One image delivery pipeline for every artwork surface: the hosted web UI
//  (through the `astrid-artwork://` scheme handler), the native player's
//  SwiftUI views, profile avatars and metadata previews. It resolves the URL
//  against the acting server, validates and decodes the bytes, deduplicates
//  concurrent requests, caches memory and disk copies per server and records
//  every outcome in `SiloDiagnostics`.
//
//  Credentials are attached only when the target stays on the acting server
//  origin and inside its path prefix; direct object-storage and provider URLs
//  never receive Silo headers. Redirects follow the same rule and never
//  downgrade HTTPS to HTTP.
//

import CryptoKit
import Foundation

nonisolated struct ArtworkImageRequest: Equatable, Sendable {
    let rawURL: String?
    let kind: ArtworkKind
    let mediaID: String?
    let server: ArtworkServerContext?
    /// A trusted local cached artwork file (for downloaded playback). Only
    /// the typed `URL?` initializer can opt into file URLs; raw string
    /// requests, including every reference coming from Silo or the web UI,
    /// keep rejecting the file scheme through `ArtworkURLResolver`.
    let localFileURL: URL?

    init(rawURL: String?, kind: ArtworkKind = .unknown, mediaID: String? = nil, server: ArtworkServerContext? = nil) {
        self.rawURL = rawURL
        self.kind = kind
        self.mediaID = mediaID
        self.server = server
        localFileURL = nil
    }

    init(url: URL?, kind: ArtworkKind = .unknown, mediaID: String? = nil, server: ArtworkServerContext? = nil) {
        rawURL = url?.absoluteString
        self.kind = kind
        self.mediaID = mediaID
        self.server = server
        localFileURL = url?.isFileURL == true ? url : nil
    }
}

nonisolated enum ArtworkCachePolicy: Equatable, Sendable {
    /// Reuse memory and disk copies when present.
    case normal
    /// Bypass cached copies and fetch fresh bytes (mutable, unversioned
    /// avatar paths must not hide a replaced photo).
    case refresh
}

actor ArtworkImagePipeline {
    static let shared = ArtworkImagePipeline()

    /// Artwork larger than this is refused rather than loaded into memory.
    static let maximumBytes = 32 * 1024 * 1024
    static let memoryLimitBytes = 64 * 1024 * 1024

    let session: URLSession
    let diagnostics: SiloDiagnostics
    let cacheRoot: URL
    var memory: [String: ArtworkMemoryEntry] = [:]
    var memoryBytes = 0
    var accessCounter: UInt64 = 0
    var pending: [String: ArtworkPendingRequest] = [:]

    init(
        session: URLSession? = nil,
        diagnostics: SiloDiagnostics = .shared,
        cacheRoot: URL? = nil
    ) {
        self.diagnostics = diagnostics
        self.cacheRoot = cacheRoot ?? URL.cachesDirectory.appending(path: "Astrid/Artwork")
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 60
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
            configuration.waitsForConnectivity = false
            configuration.httpShouldSetCookies = false
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpCookieStorage = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    // MARK: - Loading

    func load(
        _ request: ArtworkImageRequest, cachePolicy: ArtworkCachePolicy = .normal
    ) async throws -> ArtworkImageData {
        let started = ContinuousClock.now
        if let localFileURL = request.localFileURL {
            return try await loadLocalFile(
                localFileURL, request: request, started: started)
        }
        let raw = request.rawURL ?? ""
        switch ArtworkURLResolver.resolve(request.rawURL, against: request.server?.baseURL) {
        case .failure(let error):
            recordResolutionFailure(error, raw: raw, request: request, started: started)
            throw ArtworkImageError.resolution(error)
        case .success(let resolved):
            let serverIdentity = request.server?.identity ?? "external"
            let cacheKey = "\(serverIdentity)|\(resolved.string)"
            if cachePolicy == .normal, let hit = memoryHit(cacheKey) {
                recordCacheHit(hit, raw: raw, resolved: resolved.string, request: request, started: started)
                return hit
            }
            if cachePolicy == .normal,
               let hit = diskHit(cacheKey: cacheKey, resolved: resolved, request: request) {
                recordCacheHit(hit, raw: raw, resolved: resolved.string, request: request, started: started)
                return hit
            }
            return try await fetchDeduplicated(
                request: request, resolved: resolved, raw: raw,
                cacheKey: cacheKey, started: started)
        }
    }

    private func fetchDeduplicated(
        request: ArtworkImageRequest,
        resolved: ArtworkURLResolver.Resolved,
        raw: String,
        cacheKey: String,
        started: ContinuousClock.Instant
    ) async throws -> ArtworkImageData {
        let waiter = UUID()
        let task: Task<ArtworkImageData, Error>
        if var entry = pending[cacheKey] {
            entry.waiters.insert(waiter)
            pending[cacheKey] = entry
            task = entry.task
        } else {
            let newTask = Task<ArtworkImageData, Error> { [weak self] in
                guard let self else { throw ArtworkImageError.cancelled }
                do {
                    let result = try await self.fetchNetwork(
                        request: request, resolved: resolved, raw: raw,
                        cacheKey: cacheKey, started: started)
                    await self.finishPending(cacheKey)
                    return result
                } catch {
                    await self.finishPending(cacheKey)
                    throw error
                }
            }
            pending[cacheKey] = ArtworkPendingRequest(task: newTask, waiters: [waiter])
            task = newTask
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { await self.cancelWaiter(key: cacheKey, waiter: waiter) }
        }
    }

    private func finishPending(_ key: String) {
        pending.removeValue(forKey: key)
    }

    private func cancelWaiter(key: String, waiter: UUID) {
        guard var entry = pending[key] else { return }
        entry.waiters.remove(waiter)
        if entry.waiters.isEmpty {
            pending.removeValue(forKey: key)
            entry.task.cancel()
        } else {
            pending[key] = entry
        }
    }
}
