//
//  DownloadCapability.swift
//  Astrid
//
//  The downloadable-media capability Silo reports, and the client that reads it.
//  Every shape follows `contracts/api/v2/openapi.json` (`DownloadCapability`,
//  operation `getDownloadCapability`) and `docs/downloads-api.md` §3 of
//  https://github.com/Silo-Server/silo-server (inspected 2026-12-15).
//
//  The capability document is additive: decoding keeps only the members the
//  downloads page reads and tolerates any future member, so a newer server never
//  fails Astrid's decode.
//

import Foundation

/// `getDownloadCapability`: whether downloads are available for the acting
/// profile, and the optional download features the server advertises.
nonisolated struct DownloadCapability: Decodable, Equatable, Sendable {
    /// Support and configuration state, not health:
    /// `available`, `disabled`, `not_configured` or `unsupported`.
    let state: String?
    /// The downloads feature is enabled on the server.
    let enabled: Bool?
    /// This user may download at all.
    let downloadAllowed: Bool?
    /// The effective answer for the calling profile: `download_allowed` and
    /// not refused by demo mode.
    let allowed: Bool?
    /// Ordered quality values this user may request now, in the server's
    /// order. Always an array on the wire; `[]` means downloads are
    /// unavailable for this account. Optional here so a partial document
    /// still decodes.
    let qualityPresets: [String]?
    /// Per-season batch downloads are available.
    let seasonDownload: Bool?
    /// Auto-download subscriptions are available.
    let seriesMonitoring: Bool?
    /// The native byte routes (`GET /downloads/{id}/file`) are available.
    let fileDelivery: Bool?
    /// The full native creation flow is available.
    let boundedCreation: Bool?
    /// Bounded manifest and batch-manifest operations are available.
    let boundedManifests: Bool?
    /// Opaque revision of this capability document.
    let revision: String?

    private enum CodingKeys: String, CodingKey {
        case state, enabled, allowed, revision
        case downloadAllowed = "download_allowed"
        case qualityPresets = "quality_presets"
        case seasonDownload = "season_download"
        case seriesMonitoring = "series_monitoring"
        case fileDelivery = "file_delivery"
        case boundedCreation = "bounded_creation"
        case boundedManifests = "bounded_manifests"
    }

    init(
        state: String?,
        enabled: Bool?,
        downloadAllowed: Bool?,
        allowed: Bool?,
        qualityPresets: [String]?,
        seasonDownload: Bool? = nil,
        seriesMonitoring: Bool? = nil,
        fileDelivery: Bool? = nil,
        boundedCreation: Bool? = nil,
        boundedManifests: Bool? = nil,
        revision: String? = nil
    ) {
        self.state = state
        self.enabled = enabled
        self.downloadAllowed = downloadAllowed
        self.allowed = allowed
        self.qualityPresets = qualityPresets
        self.seasonDownload = seasonDownload
        self.seriesMonitoring = seriesMonitoring
        self.fileDelivery = fileDelivery
        self.boundedCreation = boundedCreation
        self.boundedManifests = boundedManifests
        self.revision = revision
    }
}

/// The downloads capability reads Astrid makes, all with an explicit profile.
nonisolated protocol DownloadCapabilityReading: Sendable {
    /// `getDownloadCapability` (`GET /api/v2/capabilities/downloads`).
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability
}

extension HomeClient: DownloadCapabilityReading {
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        try await get(
            SiloRequestURL.make(entryPoint: .downloadCapability, baseURL: scope.baseURL),
            scope: scope,
            decoding: DownloadCapability.self,
            operationName: "getDownloadCapability"
        )
    }
}
