//
//  WebDownloadsPayloads.swift
//  Astrid
//
//  The downloads wire shapes, in lockstep with the matching payload types in
//  Frontend/src/bridge/types.ts. They carry decisions already made by
//  `DownloadPolicy`; the frontend only draws them.
//

import Foundation

/// A quality preset with its label facts, camelCase on the bridge.
nonisolated struct WebDownloadQuality: Codable, Equatable, Sendable {
    let preset: String
    let bitrateKbps: Int?
    let maxHeight: Int?

    init(_ option: DownloadQualityOption) {
        preset = option.preset
        bitrateKbps = option.bitrateKbps
        maxHeight = option.maxHeight
    }
}

/// `downloads.capability` and the `downloads.capabilityChanged` event: whether
/// the acting profile may download, and what the server offers it.
///
/// - `available`: downloads are enabled on the server and allowed for this
///   profile.
/// - `disabled`: the server answered no. `reason` says whose decision it was.
/// - `unavailable`: there is no usable answer. `reason` is `unsupported`,
///   `error` or `unknown` (not read yet).
nonisolated struct WebDownloadsCapabilityState: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.capability.v2"

    let schema: String
    let availability: String
    let reason: DownloadRefusal?
    /// The presets the profile may request, in the server's order. Empty
    /// unless downloads are available.
    var qualities: [WebDownloadQuality] = []
    /// A single title can be created and its bytes fetched.
    var canDownload = false
    /// Seasons and whole series can be downloaded.
    var canDownloadSeasons = false
    var canMonitorSeries = false
    /// Why the capability request failed, when it did.
    var failure: WebLoadFailure?

    init(_ state: DownloadCapabilityModel.State) {
        schema = Self.schemaVersion
        switch state {
        case .known(let policy):
            reason = policy.refusal
            switch policy.refusal {
            case nil: availability = "available"
            case .serverDisabled, .accountNotAllowed: availability = "disabled"
            default: availability = "unavailable"
            }
            qualities = policy.qualities.map(WebDownloadQuality.init)
            canDownload = policy.canTransfer
            canDownloadSeasons = policy.canBatch
            canMonitorSeries = policy.canMonitorSeries
        case .unknown:
            availability = "unavailable"
            reason = .unknown
        case .unsupported:
            availability = "unavailable"
            reason = .unsupported
        case .failed(let loadFailure):
            availability = "unavailable"
            reason = .error
            failure = WebLoadFailure(loadFailure)
        }
    }
}

/// `downloads.eligibility`: whether one title, episode or season can be offered
/// for download. An offer, not a permission: Silo authorises the request.
nonisolated struct WebDownloadEligibility: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.eligibility.v1"

    let schema: String
    let itemID: String
    let episodeID: String?
    let seasonNumber: Int?
    let eligible: Bool
    let reason: DownloadRefusal?
    let qualities: [WebDownloadQuality]
    /// The request may name a specific version (`media_file_id`).
    let acceptsVersion: Bool

    init(itemID: String, episodeID: String?, seasonNumber: Int?, eligibility: DownloadEligibility) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.episodeID = episodeID
        self.seasonNumber = seasonNumber
        eligible = eligibility.isEligible
        reason = eligibility.refusal
        qualities = eligibility.qualities.map(WebDownloadQuality.init)
        acceptsVersion = eligibility.acceptsVersion
    }
}
