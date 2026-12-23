//
//  DownloadPolicy.swift
//  Astrid
//
//  The one reading of Silo's download capability. Every download feature asks
//  this file what the acting profile may be offered, so no screen or transfer
//  code interprets the wire flags itself.
//
//  The answers decide what Astrid offers, never what is permitted: Silo
//  authorises every create, file and manifest request again and its refusal is
//  final. Anything missing, unknown or unread is a "no".
//

import Foundation

/// Why a download cannot be offered. The raw values cross the bridge.
nonisolated enum DownloadRefusal: String, Codable, Equatable, Sendable {
    /// The capability or the item's facts have not been established.
    case unknown
    /// The capability could not be read or understood.
    case error
    /// The server does not serve the downloads API.
    case unsupported
    /// Downloads are switched off, or not configured, on the server.
    case serverDisabled
    /// The server refuses this account or profile, including demo mode.
    case accountNotAllowed
    /// The server lacks an operation this kind of download needs.
    case operationUnavailable
    /// Silo has no Astrid-supported download for this kind of item.
    case mediaNotSupported
    /// The item has no media file this profile can open.
    case noFile
    /// Every offered preset is above the profile's playback quality ceiling.
    case qualityUnavailable
}

/// What one download request would name, in `createDownloads` terms.
nonisolated enum DownloadTarget: Equatable, Sendable {
    case movie(contentID: String)
    /// An episode is requested through its series (`content_id`) and its own
    /// id (`episode_id`).
    case episode(seriesID: String, episodeID: String)
    /// Season 0 is Specials.
    case season(seriesID: String, seasonNumber: Int)
    case series(seriesID: String)

    var isBatch: Bool {
        switch self {
        case .movie, .episode: false
        case .season, .series: true
        }
    }
}

/// A target with what the catalog says about its files.
nonisolated struct DownloadSubject: Equatable, Sendable {
    let target: DownloadTarget
    /// Nil when the catalog did not say.
    let hasMediaFile: Bool?
    /// The lowest readable version height, when the catalog reported one.
    var minReadableVersionHeight: Int?
}

/// Whether one item can be offered for download, and with which choices.
nonisolated struct DownloadEligibility: Equatable, Sendable {
    let target: DownloadTarget?
    let refusal: DownloadRefusal?
    /// The presets this request may name, in the server's order.
    let qualities: [DownloadQualityOption]
    /// Whether the request may name a `media_file_id`.
    let acceptsVersion: Bool

    var isEligible: Bool { refusal == nil }

    static func refused(_ refusal: DownloadRefusal, target: DownloadTarget? = nil) -> DownloadEligibility {
        DownloadEligibility(target: target, refusal: refusal, qualities: [], acceptsVersion: false)
    }
}

/// The capability document, interpreted for the profile that read it.
nonisolated struct DownloadPolicy: Equatable, Sendable {
    static let originalPreset = "original"

    let capability: DownloadCapability
    /// The acting profile's playback quality ceiling, in pixels, when known.
    let maxOriginalHeight: Int?

    init(capability: DownloadCapability, maxOriginalHeight: Int? = nil) {
        self.capability = capability
        self.maxOriginalHeight = maxOriginalHeight
    }

    /// Parses a profile quality ceiling such as `1080p` or `2160p`. An empty
    /// or unrecognized value means no known ceiling.
    static func resolutionHeight(_ value: String?) -> Int? {
        guard let value else { return nil }
        let digits = value.trimmingCharacters(in: .whitespaces).lowercased().prefix { $0.isNumber }
        guard !digits.isEmpty, let height = Int(digits), height > 0 else { return nil }
        return height
    }

    /// Why the profile may not download at all, the server's switch first.
    var refusal: DownloadRefusal? {
        switch capability.state {
        case "available": break
        case "disabled", "not_configured": return .serverDisabled
        case "unsupported": return .unsupported
        // Not a documented state: the answer cannot be relied on.
        default: return .error
        }
        guard capability.enabled == true else { return .serverDisabled }
        // `allowed` already folds in `download_allowed` and demo mode. An empty
        // preset list is the documented "unavailable for this account".
        guard capability.allowed == true, capability.downloadAllowed != false,
              capability.qualityPresets?.isEmpty == false else { return .accountNotAllowed }
        return nil
    }

    /// The presets the profile may request, in the server's order. The preset
    /// list is authoritative; the options only add label facts.
    var qualities: [DownloadQualityOption] {
        guard refusal == nil else { return [] }
        return (capability.qualityPresets ?? []).map { preset in
            capability.qualityOptions?.first { $0.preset == preset } ?? DownloadQualityOption(preset: preset)
        }
    }

    /// Creating an entry and fetching its bytes are advertised separately, and
    /// a download needs both.
    var canTransfer: Bool {
        refusal == nil && capability.boundedCreation == true && capability.fileDelivery == true
    }

    /// Season and whole-series batches. Silo has no flag for a whole series
    /// alone, so both follow `season_download`.
    var canBatch: Bool { canTransfer && capability.seasonDownload == true }

    /// Series monitors: the feature, and the operations that manage one.
    var canMonitorSeries: Bool {
        refusal == nil && capability.seriesMonitoring == true
            && capability.subscriptionReads == true && capability.subscriptionMutations == true
            && capability.monitoringModes?.isEmpty == false
    }

    func eligibility(for subject: DownloadSubject) -> DownloadEligibility {
        let target = subject.target
        if let refusal { return .refused(refusal, target: target) }
        guard target.isBatch ? canBatch : canTransfer else {
            return .refused(.operationUnavailable, target: target)
        }
        if subject.hasMediaFile == false { return .refused(.noFile, target: target) }
        // A batch resolves each episode's file on the server and lists the ones
        // it skipped; a single item has to have one.
        if subject.hasMediaFile == nil, !target.isBatch { return .refused(.unknown, target: target) }
        let offered = target.isBatch && capability.bulkQuality != true
            ? qualities.filter { $0.preset == Self.originalPreset }
            : qualities
        // The capability is per profile, not per title. When both the profile's
        // ceiling and a single item's readable version heights are known, an
        // original whose every readable version is above the ceiling is not
        // offered. Silo still authorizes the create request.
        let filtered: [DownloadQualityOption]
        if !target.isBatch, let ceiling = maxOriginalHeight,
           let lowest = subject.minReadableVersionHeight, lowest > ceiling {
            filtered = offered.filter { $0.preset != Self.originalPreset }
        } else {
            filtered = offered
        }
        guard !filtered.isEmpty else {
            return .refused(
                offered.isEmpty ? .operationUnavailable : .qualityUnavailable, target: target)
        }
        return DownloadEligibility(
            target: target,
            refusal: nil,
            qualities: filtered,
            acceptsVersion: !target.isBatch || capability.batchVersion == true
        )
    }
}

// MARK: - Subjects from a title page

extension TitleDetailModel {
    /// What a download of this page's title, or of one of its episodes or
    /// seasons, would name. Nil when the page has not loaded or does not hold
    /// the requested part; the refusal says why the kind cannot be downloaded.
    func downloadSubject(episodeID: String? = nil, seasonNumber: Int? = nil) -> Result<DownloadSubject, DownloadRefusalError> {
        guard loading == .loaded, let detail else { return .failure(.init(refusal: .unknown)) }
        if let episodeID {
            return episodeSubject(episodeID, seriesID: detail.isSeries ? detail.id : detail.seriesID)
        }
        if let seasonNumber {
            guard detail.isSeries, seasons.contains(where: { $0.seasonNumber == seasonNumber }) else {
                return .failure(.init(refusal: .unknown))
            }
            return .success(DownloadSubject(
                target: .season(seriesID: detail.id, seasonNumber: seasonNumber),
                hasMediaFile: hasMediaFile(inSeasons: [seasonNumber])
            ))
        }
        return titleSubject(detail)
    }

    private func titleSubject(_ detail: TitleDetail) -> Result<DownloadSubject, DownloadRefusalError> {
        switch detail.kind {
        case "movie":
            return .success(DownloadSubject(
                target: .movie(contentID: detail.id), hasMediaFile: detail.hasMediaFile,
                minReadableVersionHeight: detail.minReadableVersionHeight
            ))
        case "episode":
            guard let seriesID = detail.seriesID, !seriesID.isEmpty else { return .failure(.init(refusal: .unknown)) }
            return .success(DownloadSubject(
                target: .episode(seriesID: seriesID, episodeID: detail.id),
                hasMediaFile: detail.hasMediaFile,
                minReadableVersionHeight: detail.minReadableVersionHeight
            ))
        case "season":
            guard let seriesID = detail.seriesID, !seriesID.isEmpty, let number = detail.seasonNumber else {
                return .failure(.init(refusal: .unknown))
            }
            return .success(DownloadSubject(
                target: .season(seriesID: seriesID, seasonNumber: number), hasMediaFile: nil
            ))
        case "series":
            return .success(DownloadSubject(
                target: .series(seriesID: detail.id), hasMediaFile: hasMediaFile(inSeasons: seasons.map(\.seasonNumber))
            ))
        default:
            return .failure(.init(refusal: .mediaNotSupported))
        }
    }

    private func episodeSubject(_ episodeID: String, seriesID: String?) -> Result<DownloadSubject, DownloadRefusalError> {
        guard let seriesID, !seriesID.isEmpty,
              let episode = episodesBySeason.values.lazy.flatMap({ $0 }).first(where: { $0.id == episodeID }) else {
            return .failure(.init(refusal: .unknown))
        }
        return .success(DownloadSubject(
            target: .episode(seriesID: seriesID, episodeID: episodeID), hasMediaFile: episode.hasReadableFile
        ))
    }

    /// False only when every named season's episodes were read and none has a
    /// file: a season that failed to load is unknown, not empty.
    private func hasMediaFile(inSeasons numbers: [Int]) -> Bool? {
        let lists = numbers.map { episodesBySeason[$0] ?? [] }
        if lists.contains(where: { $0.contains(where: \.hasReadableFile) }) { return true }
        return lists.isEmpty || lists.contains(where: \.isEmpty) ? nil : false
    }
}

/// A refusal as the failure of building a subject.
nonisolated struct DownloadRefusalError: Error, Equatable {
    let refusal: DownloadRefusal
}
