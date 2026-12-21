//
//  WebDownloadsPayloads.swift
//  Astrid
//
//  The downloads page's wire shapes, in lockstep with the matching payload
//  types in Frontend/src/bridge/types.ts.
//

import Foundation

/// `downloads.capability`: what the Downloads page may offer the acting
/// profile. `availability` folds the server's `getDownloadCapability` answer
/// into the three states the page draws:
///
/// - `available`: downloads are enabled on the server and allowed for this
///   profile (`enabled && allowed`).
/// - `disabled`: the server answered and downloads are off, or this profile
///   may not download. `reason` names which.
/// - `unavailable`: the server did not answer the capability at all (for
///   example a server that predates the downloads API), or the request failed.
///   `reason` is `unsupported` or `error`.
nonisolated struct WebDownloadsCapabilityState: Codable, Equatable, Sendable {
    static let schemaVersion = "downloads.capability.v1"

    let schema: String
    /// `available`, `disabled` or `unavailable`.
    let availability: String
    /// Why downloads are not available, when they are not:
    /// `serverDisabled`, `accountNotAllowed`, `unsupported` or `error`.
    let reason: String?
    /// The server's coarse `state` (`available`, `disabled`,
    /// `not_configured`, `unsupported`) when it answered.
    let serverState: String?
    /// The outgoing `quality_presets`, in the server's order. Empty unless
    /// downloads are available.
    let qualityPresets: [String]
    let seasonDownload: Bool
    let seriesMonitoring: Bool
    let fileDelivery: Bool
    let boundedCreation: Bool
    let boundedManifests: Bool
    /// Why the capability request failed, when it did.
    let failure: WebLoadFailure?
    /// The opaque capability revision the answer came from, when the server
    /// sent one.
    let revision: String?

    init(
        availability: String,
        reason: String?,
        serverState: String?,
        qualityPresets: [String],
        seasonDownload: Bool,
        seriesMonitoring: Bool,
        fileDelivery: Bool,
        boundedCreation: Bool,
        boundedManifests: Bool,
        failure: WebLoadFailure?,
        revision: String?
    ) {
        schema = Self.schemaVersion
        self.availability = availability
        self.reason = reason
        self.serverState = serverState
        self.qualityPresets = qualityPresets
        self.seasonDownload = seasonDownload
        self.seriesMonitoring = seriesMonitoring
        self.fileDelivery = fileDelivery
        self.boundedCreation = boundedCreation
        self.boundedManifests = boundedManifests
        self.failure = failure
        self.revision = revision
    }
}

extension WebDownloadsCapabilityState {
    /// Folds the documented capability into the page's state.
    ///
    /// Per `docs/downloads-api.md` §3, `enabled` says the feature is on for
    /// the server, `allowed` is the effective answer for the calling profile,
    /// and an empty `quality_presets` means downloads are unavailable for the
    /// account. Any one of those being off reads as `disabled`, with the most
    /// specific reason first: the server switch, then the account, then the
    /// empty preset list.
    init(capability: DownloadCapability) {
        let enabled = capability.enabled == true
        let allowed = capability.allowed == true
        let presets = capability.qualityPresets ?? []
        let serverState = capability.state
        if enabled, allowed, !presets.isEmpty {
            self.init(
                availability: "available",
                reason: nil,
                serverState: serverState,
                qualityPresets: presets,
                seasonDownload: capability.seasonDownload == true,
                seriesMonitoring: capability.seriesMonitoring == true,
                fileDelivery: capability.fileDelivery == true,
                boundedCreation: capability.boundedCreation == true,
                boundedManifests: capability.boundedManifests == true,
                failure: nil,
                revision: capability.revision
            )
            return
        }
        // Enabled and allowed, yet no preset is offered: the account is not
        // granted downloads, so the account reason covers both.
        let reason = !enabled || serverState == "disabled" || serverState == "not_configured"
            ? "serverDisabled"
            : "accountNotAllowed"
        self.init(
            availability: "disabled",
            reason: reason,
            serverState: serverState,
            qualityPresets: [],
            seasonDownload: false,
            seriesMonitoring: false,
            fileDelivery: false,
            boundedCreation: false,
            boundedManifests: false,
            failure: nil,
            revision: capability.revision
        )
    }

    /// A server that did not answer (or refused) the capability: downloads
    /// cannot be offered, and the page says so in a friendly way.
    static func unavailable(failure: WebLoadFailure?, reason: String) -> WebDownloadsCapabilityState {
        WebDownloadsCapabilityState(
            availability: "unavailable",
            reason: reason,
            serverState: nil,
            qualityPresets: [],
            seasonDownload: false,
            seriesMonitoring: false,
            fileDelivery: false,
            boundedCreation: false,
            boundedManifests: false,
            failure: failure,
            revision: nil
        )
    }
}
