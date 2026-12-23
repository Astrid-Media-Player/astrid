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
    /// The highest readable version height, when the catalog reported one.
    var maxReadableVersionHeight: Int?

    init(
        target: DownloadTarget, hasMediaFile: Bool?,
        minReadableVersionHeight: Int? = nil, maxReadableVersionHeight: Int? = nil
    ) {
        self.target = target
        self.hasMediaFile = hasMediaFile
        self.minReadableVersionHeight = minReadableVersionHeight
        self.maxReadableVersionHeight = maxReadableVersionHeight
    }
}

/// Why a server quality preset cannot be offered for this particular target.
/// Raw values cross the bridge so the UI can explain a disabled option.
nonisolated enum DownloadQualityUnavailableReason: String, Codable, Equatable, Sendable {
    /// The preset's advertised height is above the profile's playback limit.
    case playbackCeiling
    /// The preset would advertise a resolution above the title's source.
    case sourceResolution
    /// A batch without bulk quality can only request the original.
    case batchQuality
}

/// One server quality preset and whether this target may request it.
nonisolated struct DownloadQualityOffer: Equatable, Sendable {
    let quality: DownloadQualityOption
    let unavailableReason: DownloadQualityUnavailableReason?

    var isAvailable: Bool { unavailableReason == nil }
}

/// Whether one item can be offered for download, and with which choices.
nonisolated struct DownloadEligibility: Equatable, Sendable {
    let target: DownloadTarget?
    let refusal: DownloadRefusal?
    /// The presets this request may name, in the server's order.
    let qualities: [DownloadQualityOption]
    /// Every server preset in order, including disabled ones and why.
    let qualityOffers: [DownloadQualityOffer]
    /// Whether the request may name a `media_file_id`.
    let acceptsVersion: Bool
    /// The profile's playback quality ceiling for these choices, when known.
    let playbackCeiling: Int?
    /// The title's highest readable source height, when known.
    let maxSourceHeight: Int?

    var isEligible: Bool { refusal == nil }

    static func refused(
        _ refusal: DownloadRefusal, target: DownloadTarget? = nil,
        playbackCeiling: Int? = nil, maxSourceHeight: Int? = nil
    ) -> DownloadEligibility {
        DownloadEligibility(
            target: target, refusal: refusal, qualities: [], qualityOffers: [],
            acceptsVersion: false, playbackCeiling: playbackCeiling, maxSourceHeight: maxSourceHeight)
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

    /// Presets worth listing for this profile: a preset whose advertised
    /// height is above the profile's playback ceiling is never offered, while
    /// original stays listed because a title may still have a version within
    /// the ceiling. Per-title source ceilings are applied in eligibility.
    var profileQualities: [DownloadQualityOption] {
        guard let ceiling = maxOriginalHeight else { return qualities }
        return qualities.filter { option in
            guard option.preset != Self.originalPreset, let height = option.maxHeight else {
                return true
            }
            return height <= ceiling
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
        let ceiling = maxOriginalHeight
        let sourceHeight = subject.maxReadableVersionHeight
        if let refusal {
            return .refused(
                refusal, target: target, playbackCeiling: ceiling, maxSourceHeight: sourceHeight)
        }
        guard target.isBatch ? canBatch : canTransfer else {
            return .refused(.operationUnavailable, target: target, playbackCeiling: ceiling)
        }
        if subject.hasMediaFile == false { return .refused(.noFile, target: target) }
        // A batch resolves each episode's file on the server and lists the ones
        // it skipped; a single item has to have one.
        if subject.hasMediaFile == nil, !target.isBatch { return .refused(.unknown, target: target) }
        let offers = qualities.map { option in
            DownloadQualityOffer(
                quality: option,
                unavailableReason: unavailableReason(for: option, target: target, subject: subject))
        }
        let available = offers.filter(\.isAvailable).map(\.quality)
        let acceptsVersion = !target.isBatch || capability.batchVersion == true
        guard !available.isEmpty else {
            return DownloadEligibility(
                target: target,
                refusal: offers.isEmpty ? .operationUnavailable : .qualityUnavailable,
                qualities: [],
                qualityOffers: offers,
                acceptsVersion: acceptsVersion,
                playbackCeiling: ceiling,
                maxSourceHeight: sourceHeight
            )
        }
        return DownloadEligibility(
            target: target,
            refusal: nil,
            qualities: available,
            qualityOffers: offers,
            acceptsVersion: acceptsVersion,
            playbackCeiling: ceiling,
            maxSourceHeight: sourceHeight
        )
    }

    private func unavailableReason(
        for option: DownloadQualityOption, target: DownloadTarget, subject: DownloadSubject
    ) -> DownloadQualityUnavailableReason? {
        // A profile ceiling and the selected media's source resolution both
        // cap what can honestly be offered; Silo never upscales a source or
        // exceeds the profile's playback limit. Batch subjects carry the
        // aggregate across their episodes (the lowest guaranteed source and
        // the highest source every episode can reach).
        if option.preset == Self.originalPreset {
            if let ceiling = maxOriginalHeight,
               let lowest = subject.minReadableVersionHeight, lowest > ceiling {
                return .playbackCeiling
            }
            return nil
        }
        if target.isBatch, capability.bulkQuality != true {
            return .batchQuality
        }
        if let ceiling = maxOriginalHeight, let height = option.maxHeight, height > ceiling {
            return .playbackCeiling
        }
        if let sourceHeight = subject.maxReadableVersionHeight,
           let height = option.maxHeight, height > sourceHeight {
            return .sourceResolution
        }
        return nil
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
            let heights = aggregatedSourceHeights(inSeasons: [seasonNumber])
            return .success(DownloadSubject(
                target: .season(seriesID: detail.id, seasonNumber: seasonNumber),
                hasMediaFile: hasMediaFile(inSeasons: [seasonNumber]),
                minReadableVersionHeight: heights.min,
                maxReadableVersionHeight: heights.max
            ))
        }
        return titleSubject(detail)
    }

    private func titleSubject(_ detail: TitleDetail) -> Result<DownloadSubject, DownloadRefusalError> {
        switch detail.kind {
        case "movie":
            return .success(DownloadSubject(
                target: .movie(contentID: detail.id), hasMediaFile: detail.hasMediaFile,
                minReadableVersionHeight: detail.minReadableVersionHeight,
                maxReadableVersionHeight: detail.maxReadableVersionHeight
            ))
        case "episode":
            guard let seriesID = detail.seriesID, !seriesID.isEmpty else { return .failure(.init(refusal: .unknown)) }
            return .success(DownloadSubject(
                target: .episode(seriesID: seriesID, episodeID: detail.id),
                hasMediaFile: detail.hasMediaFile,
                minReadableVersionHeight: detail.minReadableVersionHeight,
                maxReadableVersionHeight: detail.maxReadableVersionHeight
            ))
        case "season":
            guard let seriesID = detail.seriesID, !seriesID.isEmpty, let number = detail.seasonNumber else {
                return .failure(.init(refusal: .unknown))
            }
            let heights = aggregatedSourceHeights(inSeasons: [number])
            return .success(DownloadSubject(
                target: .season(seriesID: seriesID, seasonNumber: number), hasMediaFile: nil,
                minReadableVersionHeight: heights.min,
                maxReadableVersionHeight: heights.max
            ))
        case "series":
            let numbers = seasons.map(\.seasonNumber)
            let heights = aggregatedSourceHeights(inSeasons: numbers)
            return .success(DownloadSubject(
                target: .series(seriesID: detail.id),
                hasMediaFile: hasMediaFile(inSeasons: numbers),
                minReadableVersionHeight: heights.min,
                maxReadableVersionHeight: heights.max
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
            target: .episode(seriesID: seriesID, episodeID: episodeID),
            hasMediaFile: episode.hasReadableFile,
            minReadableVersionHeight: episode.readableFileHeights.min(),
            maxReadableVersionHeight: episode.readableFileHeights.max()
        ))
    }

    /// Aggregate source capability across the selected episodes. For original
    /// quality every episode needs a version within the playback ceiling, so
    /// the worst episode's lowest readable height is kept; for a bitrate
    /// preset every episode must be able to reach the preset's height, so the
    /// least capable episode's highest height is kept. Episodes with no known
    /// resolution stay unknown rather than being assumed capable.
    private func aggregatedSourceHeights(inSeasons numbers: [Int]) -> (min: Int?, max: Int?) {
        let episodes = numbers.flatMap { episodesBySeason[$0] ?? [] }
        var worstMinimum: Int?
        var lowestMaximum: Int?
        for episode in episodes where episode.hasReadableFile {
            guard let episodeMin = episode.readableFileHeights.min(),
                  let episodeMax = episode.readableFileHeights.max() else { continue }
            worstMinimum = worstMinimum.map { max($0, episodeMin) } ?? episodeMin
            lowestMaximum = lowestMaximum.map { min($0, episodeMax) } ?? episodeMax
        }
        return (worstMinimum, lowestMaximum)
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
