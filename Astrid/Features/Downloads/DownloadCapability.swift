//
//  DownloadCapability.swift
//  Astrid
//
//  The downloadable-media capability Silo reports, and the client that reads it.
//  Every shape follows `contracts/api/v2/openapi.json` (`DownloadCapability`,
//  operation `getDownloadCapability`) and `docs/downloads-api.md` §3 of
//  https://github.com/Silo-Server/silo-server (inspected 2026-12-23).
//
//  The capability document is additive: a member this build does not know is
//  ignored, so a newer server never fails Astrid's decode.
//

import Foundation

/// One quality preset as the server describes it for this account
/// (`DownloadQualityOption`). Both numbers are absent for `original`.
nonisolated struct DownloadQualityOption: Codable, Equatable, Sendable {
    let preset: String
    /// The video bitrate cap.
    var bitrateKbps: Int?
    /// The tallest output the preset can produce, already reflecting the
    /// server's 4K and HEVC settings and the account's quality ceiling.
    var maxHeight: Int?

    private enum CodingKeys: String, CodingKey {
        case preset
        case bitrateKbps = "bitrate_kbps"
        case maxHeight = "max_height"
    }
}

/// `getDownloadCapability`: whether downloads are available for the acting
/// profile, and the download features the server advertises.
///
/// This is the wire document only. Every member is optional so a partial
/// document still decodes; `DownloadPolicy` is the one place that reads it, and
/// treats a missing member as "no".
nonisolated struct DownloadCapability: Decodable, Equatable, Sendable {
    /// Support and configuration state, not health:
    /// `available`, `disabled`, `not_configured` or `unsupported`.
    var state: String?
    /// The downloads feature is enabled on the server.
    var enabled: Bool?
    /// This user may download at all.
    var downloadAllowed: Bool?
    /// The effective answer for the calling profile: `download_allowed` and
    /// not refused by demo mode.
    var allowed: Bool?
    /// Ordered quality values this user may request now. `[]` means downloads
    /// are unavailable for this account.
    var qualityPresets: [String]?
    /// Label facts for each of `qualityPresets`, in the same order.
    var qualityOptions: [DownloadQualityOption]?
    /// The server and account gates for converted (non-original) downloads.
    /// Already folded into `qualityPresets`.
    var transcodeEnabled: Bool?
    var transcodeUserAllowed: Bool?
    /// Per-season batch downloads are available.
    var seasonDownload: Bool?
    /// Batches accept any preset; without it they are original only.
    var bulkQuality: Bool?
    /// Batches accept `media_file_id` as a version template.
    var batchVersion: Bool?
    /// Auto-download subscriptions are available, and the modes they accept.
    var seriesMonitoring: Bool?
    var monitoringModes: [String]?
    var monitorQuality: Bool?
    var subscriptionReads: Bool?
    var subscriptionMutations: Bool?
    var boundedSubscriptionSync: Bool?
    /// The native creation flow (`POST /downloads`) is available.
    var boundedCreation: Bool?
    /// The native byte routes (`GET /downloads/{id}/file`) are available.
    var fileDelivery: Bool?
    /// Manifest and batch-manifest operations are available.
    var boundedManifests: Bool?
    /// Revision-bound status reporting is available.
    var orderedStatus: Bool?
    /// Preparing entries report their queue position or encode progress.
    var preparationProgress: Bool?
    /// An expired prepared file can be prepared again.
    var prepareAgain: Bool?
    /// A `revoked` entry asks the client to delete its local copy.
    var revokedRemovesLocal: Bool?
    /// The proxy-aware byte routes may answer `307`.
    var proxyDelivery: Bool?
    /// Browser-style direct download links can be minted.
    var directDownloadLinks: Bool?
    /// Opaque revision of this capability document.
    var revision: String?

    private enum CodingKeys: String, CodingKey {
        case state, enabled, allowed, revision
        case downloadAllowed = "download_allowed"
        case qualityPresets = "quality_presets"
        case qualityOptions = "quality_options"
        case transcodeEnabled = "transcode_enabled"
        case transcodeUserAllowed = "transcode_user_allowed"
        case seasonDownload = "season_download"
        case bulkQuality = "bulk_quality"
        case batchVersion = "batch_version"
        case seriesMonitoring = "series_monitoring"
        case monitoringModes = "monitoring_modes"
        case monitorQuality = "monitor_quality"
        case subscriptionReads = "subscription_reads"
        case subscriptionMutations = "subscription_mutations"
        case boundedSubscriptionSync = "bounded_subscription_sync"
        case boundedCreation = "bounded_creation"
        case fileDelivery = "file_delivery"
        case boundedManifests = "bounded_manifests"
        case orderedStatus = "ordered_status"
        case preparationProgress = "preparation_progress"
        case prepareAgain = "prepare_again"
        case revokedRemovesLocal = "revoked_removes_local"
        case proxyDelivery = "proxy_delivery"
        case directDownloadLinks = "direct_download_links"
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
