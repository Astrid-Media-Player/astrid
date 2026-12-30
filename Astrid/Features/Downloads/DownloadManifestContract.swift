//
//  DownloadManifestContract.swift
//  Astrid
//
//  The stable `OfflineManifest` (manifest_version 3) wire shapes stored beside
//  a downloaded media file.
//

import Foundation

// MARK: - Offline manifest

nonisolated struct DownloadManifestMarker: Decodable, Equatable, Sendable {
    let start: Double
    let end: Double
}

nonisolated struct DownloadManifestMarkerSegment: Decodable, Equatable, Sendable {
    let kind: String
    let startSeconds: Double
    let endSeconds: Double

    private enum CodingKeys: String, CodingKey {
        case kind
        case startSeconds = "start_seconds"
        case endSeconds = "end_seconds"
    }
}

nonisolated struct DownloadManifestChapter: Decodable, Equatable, Sendable {
    let index: Int
    let title: String?
    let startSeconds: Double
    let endSeconds: Double
    let thumbnailThumbhash: String?

    private enum CodingKeys: String, CodingKey {
        case index, title
        case startSeconds = "start_seconds"
        case endSeconds = "end_seconds"
        case thumbnailThumbhash = "thumbnail_thumbhash"
    }
}

nonisolated struct DownloadManifestAudioTrack: Decodable, Equatable, Sendable {
    let index: Int
    let language: String?
    let codec: String?
    let channels: Int?
    let isDefault: Bool
    let title: String?

    private enum CodingKeys: String, CodingKey {
        case index, language, codec, channels, title
        case isDefault = "default"
    }
}

nonisolated struct DownloadManifestSubtitle: Decodable, Equatable, Sendable {
    let language: String
    let format: String
    let title: String?
    let forced: Bool
    let hearingImpaired: Bool
    let external: Bool
    let revision: String?
    let fetchURL: String
    let fileSize: Int64?

    private enum CodingKeys: String, CodingKey {
        case language, format, title, forced, external, revision
        case hearingImpaired = "hearing_impaired"
        case fetchURL = "fetch_url"
        case fileSize = "file_size"
    }

    init(
        language: String, format: String, title: String? = nil, forced: Bool = false,
        hearingImpaired: Bool = false, external: Bool = false, revision: String? = nil,
        fetchURL: String, fileSize: Int64? = nil
    ) {
        self.language = language
        self.format = format
        self.title = title
        self.forced = forced
        self.hearingImpaired = hearingImpaired
        self.external = external
        self.revision = revision
        self.fetchURL = fetchURL
        self.fileSize = fileSize
    }
}

nonisolated enum DownloadManifestSubtitleSource: Equatable, Sendable {
    case external
    case embedded
    case downloaded
}

extension DownloadManifestSubtitle {
    /// The proxy reference from `fetch_url` (`external:N`, `embedded:N`, or
    /// `downloaded:N`), independent of a server path prefix or query string.
    var assetReference: String? {
        let path = URLComponents(string: fetchURL)?.path ?? fetchURL
        guard let range = path.range(of: "/subtitles/", options: .backwards) else {
            return path.split(separator: "/").last.map(String.init)
        }
        let reference = path[range.upperBound...].split(separator: "/").first
        return reference.map(String.init)
    }

    /// Classifies the cached asset by its Silo proxy reference. The manifest's
    /// `external` flag only distinguishes external sidecars from everything
    /// else; embedded sidecars and downloaded subtitles are both `external:
    /// false`, so the ref is the authoritative discriminator.
    var sourceKind: DownloadManifestSubtitleSource {
        if let reference = assetReference {
            if reference.hasPrefix("external:") { return .external }
            if reference.hasPrefix("embedded:") { return .embedded }
            if reference.hasPrefix("downloaded:") { return .downloaded }
        }
        return external ? .external : .downloaded
    }

    /// The stored subtitle row id when `fetch_url` addresses a downloaded
    /// subtitle (`downloaded:{id}`).
    var storedSubtitleID: String? {
        guard sourceKind == .downloaded, let reference = assetReference,
              let value = reference.split(separator: ":", maxSplits: 1).last,
              !value.isEmpty else { return nil }
        return String(value)
    }

    /// A concise non-empty display title, if Silo supplied one.
    var displayTitle: String? {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
}

nonisolated struct DownloadManifestIntegrity: Decodable, Equatable, Sendable {
    let expectedBytes: Int64?
    let mediaFileHash: String?
    let metadataETag: String?

    private enum CodingKeys: String, CodingKey {
        case expectedBytes = "expected_bytes"
        case mediaFileHash = "media_file_hash"
        case metadataETag = "metadata_etag"
    }
}

nonisolated struct DownloadManifestArtwork: Decodable, Equatable, Sendable {
    let poster: String?
    let backdrop: String?
    let logo: String?
    let seriesPoster: String?

    private enum CodingKeys: String, CodingKey {
        case poster, backdrop, logo
        case seriesPoster = "series_poster"
    }
}

nonisolated struct DownloadStableIdentity: Decodable, Equatable, Sendable {
    let stableType: String?
    let providerIDs: [String: String]?

    private enum CodingKeys: String, CodingKey {
        case stableType = "stable_type"
        case providerIDs = "provider_ids"
    }

    func matchesMovie(_ other: Self) -> Bool {
        guard stableType == "movie", other.stableType == "movie",
              let providerIDs, let others = other.providerIDs else { return false }
        var matched = false
        for (provider, id) in providerIDs where !provider.isEmpty && !id.isEmpty {
            guard let candidate = others[provider], !candidate.isEmpty else { continue }
            guard candidate == id else { return false }
            matched = true
        }
        return matched
    }
}

/// `OfflineManifest` (`manifest_version: 3`): the stable offline bundle.
nonisolated struct DownloadManifest: Decodable, Equatable, Sendable {
    let downloadID: String
    let contentID: String
    let episodeID: String?
    let type: String
    let revision: Int
    let quality: String
    let effectiveQuality: String
    let deliveryFormat: String
    let targetBitrateKbps: Int
    let mediaFileID: String
    let fileSize: Int64
    let title: String
    let year: Int?
    let overview: String?
    let runtime: Int?
    let contentRating: String?
    let genres: [String]
    let posterThumbhash: String?
    let backdropThumbhash: String?
    let seriesPosterThumbhash: String?
    let artworkURLs: DownloadManifestArtwork
    let container: String
    let codecVideo: String
    let codecAudio: String
    let resolution: String
    let hdr: Bool
    let durationSeconds: Double
    let selectedAudioTrackIndex: Int?
    let audioTracks: [DownloadManifestAudioTrack]
    let chapters: [DownloadManifestChapter]
    let intro: DownloadManifestMarker?
    let credits: DownloadManifestMarker?
    let recap: DownloadManifestMarker?
    let preview: DownloadManifestMarker?
    let markerSegments: [DownloadManifestMarkerSegment]
    let subtitles: [DownloadManifestSubtitle]
    let stableIdentity: DownloadStableIdentity?
    let integrity: DownloadManifestIntegrity
    let manifestVersion: Int
    let generatedAt: String
    let seriesID: String?
    let seriesTitle: String?
    let seasonNumber: Int?
    let episodeNumber: Int?

    private enum CodingKeys: String, CodingKey {
        case type, revision, quality, title, year, overview, runtime, genres, container, hdr, chapters
        case intro, credits, recap, preview, subtitles, integrity, resolution
        case stableIdentity = "stable_identity"
        case downloadID = "download_id"
        case contentID = "content_id"
        case episodeID = "episode_id"
        case seriesID = "series_id"
        case seriesTitle = "series_title"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case effectiveQuality = "effective_quality"
        case deliveryFormat = "delivery_format"
        case targetBitrateKbps = "target_bitrate_kbps"
        case mediaFileID = "media_file_id"
        case fileSize = "file_size"
        case contentRating = "content_rating"
        case posterThumbhash = "poster_thumbhash"
        case backdropThumbhash = "backdrop_thumbhash"
        case seriesPosterThumbhash = "series_poster_thumbhash"
        case artworkURLs = "artwork_urls"
        case codecVideo = "codec_video"
        case codecAudio = "codec_audio"
        case durationSeconds = "duration_seconds"
        case selectedAudioTrackIndex = "selected_audio_track_index"
        case audioTracks = "audio_tracks"
        case markerSegments = "marker_segments"
        case manifestVersion = "manifest_version"
        case generatedAt = "generated_at"
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        stableIdentity = try values.decodeIfPresent(DownloadStableIdentity.self, forKey: .stableIdentity)
        downloadID = try values.decodeIfPresent(String.self, forKey: .downloadID) ?? ""
        contentID = try values.decodeIfPresent(String.self, forKey: .contentID) ?? ""
        episodeID = try values.decodeIfPresent(String.self, forKey: .episodeID)
        type = try values.decodeIfPresent(String.self, forKey: .type) ?? ""
        revision = try values.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        quality = try values.decodeIfPresent(String.self, forKey: .quality) ?? "original"
        effectiveQuality = try values.decodeIfPresent(String.self, forKey: .effectiveQuality) ?? quality
        deliveryFormat = try values.decodeIfPresent(String.self, forKey: .deliveryFormat) ?? "original"
        targetBitrateKbps = try values.decodeIfPresent(Int.self, forKey: .targetBitrateKbps) ?? 0
        mediaFileID = try values.decodeIfPresent(String.self, forKey: .mediaFileID) ?? ""
        fileSize = try values.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        year = try values.decodeIfPresent(Int.self, forKey: .year)
        overview = try values.decodeIfPresent(String.self, forKey: .overview)
        runtime = try values.decodeIfPresent(Int.self, forKey: .runtime)
        contentRating = try values.decodeIfPresent(String.self, forKey: .contentRating)
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        posterThumbhash = try values.decodeIfPresent(String.self, forKey: .posterThumbhash)
        backdropThumbhash = try values.decodeIfPresent(String.self, forKey: .backdropThumbhash)
        seriesPosterThumbhash = try values.decodeIfPresent(String.self, forKey: .seriesPosterThumbhash)
        artworkURLs = try values.decodeIfPresent(DownloadManifestArtwork.self, forKey: .artworkURLs)
            ?? DownloadManifestArtwork(poster: nil, backdrop: nil, logo: nil, seriesPoster: nil)
        self.container = try values.decodeIfPresent(String.self, forKey: .container) ?? ""
        codecVideo = try values.decodeIfPresent(String.self, forKey: .codecVideo) ?? ""
        codecAudio = try values.decodeIfPresent(String.self, forKey: .codecAudio) ?? ""
        resolution = try values.decodeIfPresent(String.self, forKey: .resolution) ?? ""
        hdr = try values.decodeIfPresent(Bool.self, forKey: .hdr) ?? false
        durationSeconds = try values.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        selectedAudioTrackIndex = try values.decodeIfPresent(Int.self, forKey: .selectedAudioTrackIndex)
        audioTracks = try values.decodeIfPresent([DownloadManifestAudioTrack].self, forKey: .audioTracks) ?? []
        chapters = try values.decodeIfPresent([DownloadManifestChapter].self, forKey: .chapters) ?? []
        intro = try values.decodeIfPresent(DownloadManifestMarker.self, forKey: .intro)
        credits = try values.decodeIfPresent(DownloadManifestMarker.self, forKey: .credits)
        recap = try values.decodeIfPresent(DownloadManifestMarker.self, forKey: .recap)
        preview = try values.decodeIfPresent(DownloadManifestMarker.self, forKey: .preview)
        markerSegments = try values.decodeIfPresent([DownloadManifestMarkerSegment].self, forKey: .markerSegments) ?? []
        subtitles = try values.decodeIfPresent([DownloadManifestSubtitle].self, forKey: .subtitles) ?? []
        integrity = try values.decodeIfPresent(DownloadManifestIntegrity.self, forKey: .integrity)
            ?? DownloadManifestIntegrity(expectedBytes: nil, mediaFileHash: nil, metadataETag: nil)
        manifestVersion = try values.decodeIfPresent(Int.self, forKey: .manifestVersion) ?? 0
        generatedAt = try values.decodeIfPresent(String.self, forKey: .generatedAt) ?? ""
        seriesID = try values.decodeIfPresent(String.self, forKey: .seriesID)
        seriesTitle = try values.decodeIfPresent(String.self, forKey: .seriesTitle)
        seasonNumber = try values.decodeIfPresent(Int.self, forKey: .seasonNumber)
        episodeNumber = try values.decodeIfPresent(Int.self, forKey: .episodeNumber)
    }
}
