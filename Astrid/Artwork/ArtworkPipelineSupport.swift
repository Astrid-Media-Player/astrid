//
//  ArtworkPipelineSupport.swift
//  Astrid
//
//  Shared state and small value types for the image delivery pipeline.
//

import Foundation

nonisolated struct ArtworkCredentialState: Equatable, Sendable {
    let hasAccessToken: Bool
    let hasProfileToken: Bool

    static let none = ArtworkCredentialState(hasAccessToken: false, hasProfileToken: false)
}

/// One artwork fetch's immutable inputs plus the mutable attempt state
/// (current URL, redirect chain and which credentials were attached).
nonisolated struct ArtworkFetchState: Sendable {
    let request: ArtworkImageRequest
    let raw: String
    let resolved: ArtworkURLResolver.Resolved
    let started: ContinuousClock.Instant
    let isSignedPreset: Bool
    var currentURL: URL
    var redirects: [String] = []
    /// Set once the chain has visited another host. That host then chooses the
    /// next URL, so the account's credentials are no longer attached.
    var leftServer = false
    var credentials = ArtworkCredentialState.none

    init(
        request: ArtworkImageRequest,
        resolved: ArtworkURLResolver.Resolved,
        raw: String,
        started: ContinuousClock.Instant
    ) {
        self.request = request
        self.resolved = resolved
        self.raw = raw
        self.started = started
        isSignedPreset = ArtworkURLResolver.isSignedPreset(resolved.url)
        currentURL = resolved.url
    }

    var serverIdentity: String { request.server?.identity ?? "external" }
    var cacheReference: String { isSignedPreset ? resolved.url.path(percentEncoded: true) : resolved.string }
    var cacheKey: String { "\(serverIdentity)|\(cacheReference)" }

    /// A fresh URL must be able to load while an expired URL for the same
    /// revision is still in flight.
    var pendingKey: String { isSignedPreset ? "\(serverIdentity)|\(resolved.string)" : cacheKey }
}

nonisolated struct ArtworkMemoryEntry: Sendable {
    let image: ArtworkImageData
    let lastUse: UInt64
}

nonisolated struct ArtworkPendingRequest: Sendable {
    let id: UUID
    let task: Task<ArtworkImageData, Error>
    var waiters: Set<UUID>
}

nonisolated struct ArtworkDiskMetadata: Codable, Sendable {
    let mimeType: String
    let pixelWidth: Int?
    let pixelHeight: Int?
    let isVector: Bool
    let byteCount: Int
    let etag: String?
}
