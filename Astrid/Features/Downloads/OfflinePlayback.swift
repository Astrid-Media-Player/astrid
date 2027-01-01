//
//  OfflinePlayback.swift
//  Astrid
//
//  Plays a completed local download with the native player, using a plan built
//  from the stored offline manifest. Progress is queued locally and reconciled
//  through `POST /api/v2/sync/progress` when the server is reachable.
//

import AppKit
import Foundation
import SwiftData

nonisolated struct OfflinePlaybackData: Sendable {
    let downloadID: String
    let title: String
    let subtitle: String?
    let kind: String
    let contentID: String
    let episodeID: String?
    let mediaItemID: String
    let manifest: DownloadManifest
    let mediaURL: URL
    let subtitles: [(subtitle: DownloadManifestSubtitle, url: URL)]
    let resumePosition: Double
    /// Cached local artwork files, when downloaded with the manifest.
    let posterURL: URL?
    let backdropURL: URL?

    var isEpisode: Bool { kind == "episode" || episodeID != nil }

    /// The local saved position worth offering in the shared Resume Watching
    /// prompt, or nil for unwatched, briefly started or completed media.
    var savedResumePosition: Double? {
        resumePosition > 0 ? resumePosition : nil
    }
}

@MainActor
extension DownloadManager {
    /// The local media, manifest and cached subtitle files for one playable
    /// download, or nil if the local copy is incomplete.
    func offlinePlaybackData(downloadID: String) -> OfflinePlaybackData? {
        guard isStorageAvailable, let record = storedRecord(downloadID), record.isPlayable,
              let fileName = record.mediaFileName,
              let raw = store.readManifest(serverURL: serverURL, profileID: profileID, downloadID: downloadID),
              let manifest = try? JSONDecoder().decode(DownloadManifest.self, from: raw) else {
            return nil
        }
        let mediaURL = store.mediaURL(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID, fileName: fileName)
        guard let mediaValues = try? mediaURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              mediaValues.isRegularFile == true else { return nil }
        if let expected = manifest.integrity.expectedBytes, expected > 0,
           Int64(mediaValues.fileSize ?? 0) != expected {
            return nil
        }
        let subtitles = manifest.subtitles.compactMap { subtitle -> (DownloadManifestSubtitle, URL)? in
            let url = store.subtitleFileURL(
                for: subtitle, serverURL: serverURL, profileID: profileID, downloadID: downloadID)
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { return nil }
            if let expected = subtitle.fileSize, expected > 0,
               Int64(values.fileSize ?? 0) != expected {
                return nil
            }
            return (subtitle, url)
        }
        let mediaItemID = record.episodeID ?? manifest.episodeID ?? record.contentID
        let poster = cachedArtworkURL(downloadID: downloadID, kind: "poster")
            ?? cachedArtworkURL(downloadID: downloadID, kind: "series_poster")
        let backdrop = cachedArtworkURL(downloadID: downloadID, kind: "backdrop") ?? poster
        return OfflinePlaybackData(
            downloadID: downloadID,
            title: record.title,
            subtitle: record.subtitle,
            kind: record.kind,
            contentID: record.contentID,
            episodeID: record.episodeID,
            mediaItemID: mediaItemID,
            manifest: manifest,
            mediaURL: mediaURL,
            subtitles: subtitles,
            resumePosition: localResumePosition(mediaItemID: mediaItemID, duration: manifest.durationSeconds),
            posterURL: poster,
            backdropURL: backdrop)
    }

    /// A cached artwork file bundled with a download, validated as a non-empty
    /// regular file. The image pipeline validates the decoded bytes when shown.
    func cachedArtworkURL(downloadID: String, kind: String) -> URL? {
        let url = store.assetFileURL(
            kind: kind, serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { return nil }
        return url
    }

}

extension PlayerSession {
    /// Local offline playback: no server playback session exists; progress is
    /// queued locally and replans are local no-ops.
    var isOffline: Bool { transport is OfflinePlaybackTransport }
}

extension PlaybackRequest {
    /// Whether this request reads a local download instead of a Silo stream.
    var isOfflinePlayback: Bool { transport is OfflinePlaybackTransport }
}

/// A transport for local playback: no server session exists, and progress
/// samples are written to the offline queue instead of the playback API.
nonisolated final class OfflinePlaybackTransport: PlaybackTransport, @unchecked Sendable {
    let plan: PlaybackPlan
    private let onProgress: @Sendable (Double, Bool) async -> Void

    init(plan: PlaybackPlan, onProgress: @escaping @Sendable (Double, Bool) async -> Void) {
        self.plan = plan
        self.onProgress = onProgress
    }

    func capabilities() async throws -> PlaybackCapabilities {
        throw PlaybackTransportError.unavailable
    }

    /// The plan at the position asked for, so a retry carries on from where
    /// the file stopped instead of where it was first opened.
    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        var plan = self.plan
        if let position = request.startPositionSeconds { plan.timeline.playerStartSeconds = position }
        if let index = request.audioTrack?.index {
            plan.selectedTracks.audio = TrackIdentity(
                id: "file:\(plan.effectiveMediaFileID):audio:\(index)", index: index)
        }
        return .playable(plan)
    }

    /// A local file has no other route to offer. The session never asks.
    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        throw PlaybackTransportError.unavailable
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        await onProgress(sample.positionSeconds, false)
        return .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        if let final = request.finalSample { await onProgress(final.positionSeconds, true) }
        return StopReceipt(outcome: "stopped", stopID: request.stopID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws {}

    func fetchSubtitle(artifactURL: String) async throws -> Data {
        guard let url = URL(string: artifactURL), url.isFileURL else {
            throw PlaybackTransportError.unavailable
        }
        return try Data(contentsOf: url)
    }

    func playbackConnection() async throws -> PlaybackConnection {
        throw PlaybackTransportError.unavailable
    }
}

nonisolated enum OfflinePlaybackBuilder {
    @MainActor
    static func makeRequest(
        data: OfflinePlaybackData, manager: DownloadManager, scope: ProfileScope,
        preferences: OfflinePlaybackPreferences? = nil,
        startPosition: Double? = nil,
        queue: [String]? = nil,
        subtitleProbe: any OfflineSubtitleProbing = AetherOfflineSubtitleProbe()
    ) -> PlaybackRequest {
        let manifest = data.manifest
        let watch = offlineWatch(data: data, subtitleFallbackLanguage: preferences?.subtitleFallbackLanguage)
        let embedded = subtitleProbe.embeddedSubtitles(in: data.mediaURL)
        let initialPosition = startPosition ?? data.resumePosition
        let plan = makePlan(data, embeddedSubtitles: embedded, startPosition: initialPosition)
        let duration = manifest.durationSeconds
        let mediaItemID = data.mediaItemID
        let transport = OfflinePlaybackTransport(plan: plan) { [weak manager] position, immediate in
            await MainActor.run {
                manager?.queueProgress(
                    mediaItemID: mediaItemID, positionSeconds: position, durationSeconds: duration,
                    immediate: immediate)
            }
        }
        let probe = PlaybackCapabilityProbe.forThisMac(screen: NSScreen.main)
        let start = makeStartRequest(
            data: data, scope: scope, probe: probe, startPosition: initialPosition)
        let initialSubtitlePreference = preferences.flatMap {
            InitialSubtitlePreference(watch: watch, settings: $0.effectiveSettings)
        }
        return PlaybackRequest(
            startRequest: start,
            mediaBaseURL: URL(string: manager.serverURL) ?? URL(fileURLWithPath: "/"),
            title: data.title,
            subtitle: data.subtitle,
            seriesTitle: manifest.seriesTitle?.isEmpty == false ? manifest.seriesTitle : nil,
            scope: scope,
            watch: watch,
            year: manifest.year,
            itemID: data.mediaItemID,
            seriesID: data.episodeID != nil ? data.contentID : manifest.seriesID,
            seasonNumber: manifest.seasonNumber,
            episodeNumber: manifest.episodeNumber,
            queue: queue ?? [data.mediaItemID],
            backdropURL: data.playbackBackdropURL,
            artwork: data.playbackArtwork,
            audioTracks: manifest.audioTracks.map { track in
                WatchAudioTrack(
                    codec: track.codec, language: track.language, title: track.title,
                    embeddedTitle: nil, isDefault: track.isDefault, channels: track.channels)
            },
            effectiveAudioTrackIndex: manifest.selectedAudioTrackIndex,
            preferredSubtitleLanguage: preferences?.subtitleLanguage,
            initialSubtitlePreference: initialSubtitlePreference,
            subtitleAppearance: preferences?.playerAppearance ?? WebSubtitleAppearance(
                appearance: .default, brightness: .default,
                appearanceScope: "unavailable", brightnessScope: "unavailable"),
            subtitleSyncSeconds: preferences?.subtitleSyncSeconds ?? 0,
            episodeSpoilers: .off,
            autoPlayNext: preferences?.autoPlayNext ?? true,
            prompts: preferences?.playbackPrompts ?? .standard,
            skipIntervals: preferences?.skipIntervals ?? .standard,
            timeFormat: preferences?.playerTimeFormat ?? .auto,
            transport: transport,
            installationID: "offline",
            serverFeatures: [],
            capabilityProbe: nil,
            mixesOriginalToStereo: false,
            titleTracks: nil)
    }

    private static func makeStartRequest(
        data: OfflinePlaybackData, scope: ProfileScope, probe: PlaybackCapabilityProbe,
        startPosition: Double
    ) -> StartRequest {
        let fileID = Int(data.manifest.mediaFileID) ?? 0
        return StartRequest(
            installationID: "offline",
            fileID: fileID,
            profileID: scope.profileID,
            playbackAttemptID: UUID().uuidString.lowercased(),
            clientFeatures: [],
            qualityPreference: "auto",
            subtitleFidelityPreference: .preserve,
            startPositionSeconds: startPosition,
            progressPersistence: .client,
            audioTrack: selectedAudioTrack(fileID: fileID, manifest: data.manifest)
                .map { TrackSelection(id: $0.id, index: $0.index) },
            subtitleTrack: nil,
            metered: nil,
            bandwidthEstimateKbps: nil,
            bandwidthEstimateSource: nil,
            capabilities: probe.capabilities(server: nil),
            playbackContext: probe.context(server: nil))
    }

    /// The synthetic watch state the local manifest describes. Shared with the
    /// session controller so downloaded playback raises the same resume prompt.
    static func offlineWatch(data: OfflinePlaybackData, subtitleFallbackLanguage: String? = nil) -> WatchState {
        let manifest = data.manifest
        let fileID = Int(manifest.mediaFileID)
        let audioTracks = manifest.audioTracks.map { track in
            WatchAudioTrack(
                codec: track.codec, language: track.language, title: track.title,
                embeddedTitle: nil, isDefault: track.isDefault, channels: track.channels)
        }
        let label = [
            VideoResolutionName.displayName(for: manifest.resolution),
            manifest.codecVideo.uppercased(), manifest.codecAudio.uppercased()
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        let version = PlayableVersion(
            fileID: fileID,
            rawFileID: manifest.mediaFileID,
            resolution: manifest.resolution,
            codecVideo: manifest.codecVideo,
            codecAudio: manifest.codecAudio,
            container: manifest.container,
            durationSeconds: manifest.durationSeconds > 0 ? manifest.durationSeconds : nil,
            label: label.isEmpty ? "Original" : label,
            audioTracks: audioTracks,
            effectiveAudioTrackIndex: manifest.selectedAudioTrackIndex,
            fileName: data.mediaURL.lastPathComponent,
            filePath: nil,
            subtitles: [])
        return WatchState(
            contentID: data.mediaItemID,
            isEpisode: data.isEpisode,
            title: data.title,
            seriesTitle: manifest.seriesTitle ?? "",
            year: manifest.year,
            seriesID: data.episodeID != nil ? data.contentID : manifest.seriesID,
            seasonNumber: manifest.seasonNumber,
            episodeNumber: manifest.episodeNumber,
            versions: [version],
            backdropURL: data.backdropURL ?? data.posterURL,
            posterURL: data.posterURL ?? data.backdropURL,
            userData: nil,
            effectiveSubtitleLanguage: nil,
            hasSubtitleLanguagePreference: false,
            effectiveSubtitleFallbackLanguage: subtitleFallbackLanguage,
            effectiveSubtitleMode: nil,
            effectiveShowForcedSubtitles: nil,
            effectiveSubtitleSignature: nil)
    }

    private static func makePlan(
        _ data: OfflinePlaybackData, embeddedSubtitles: [OfflineEmbeddedSubtitle],
        startPosition: Double
    ) -> PlaybackPlan {
        let manifest = data.manifest
        let fileID = Int(manifest.mediaFileID) ?? 0
        let container = manifest.container.isEmpty ? nil : manifest.container
        return PlaybackPlan(
            planID: "offline-\(data.downloadID)",
            planAttemptKey: "offline-attempt-\(UUID().uuidString.lowercased())",
            sessionID: "offline-\(data.downloadID)-\(UUID().uuidString.lowercased())",
            expiresAt: "",
            delivery: .originalHTTP,
            stream: PlaybackStream(
                url: data.mediaURL.absoluteString,
                protocolName: nil,
                container: container,
                mimeType: nil,
                headers: [:],
                headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: 0,
                streamOriginSeconds: 0,
                playerStartSeconds: startPosition,
                timelineOffsetSeconds: 0,
                canSeekAnywhere: true,
                seekRestoration: .playerPosition,
                seekWindowStartSeconds: nil,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(
                audio: selectedAudioTrack(fileID: fileID, manifest: manifest), subtitle: nil),
            effectiveRecipe: nil,
            claims: nil,
            subtitle: SubtitleDecision(
                mode: .off, trackID: nil, artifact: nil, embedded: nil,
                hlsRendition: nil,
                inventory: makeInventory(data, embeddedSubtitles: embeddedSubtitles)),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [],
            activeQuality: nil,
            degradationWarnings: [],
            decisionReason: "offline",
            requestedMediaFileID: fileID,
            effectiveMediaFileID: fileID,
            source: makeSource(manifest: manifest, fileID: fileID),
            bandwidthLimit: nil,
            mediaTransport: .direct,
            playbackMethod: nil,
            adaptationReasons: [])
    }

    private struct ManifestSubtitleAsset {
        let offset: Int
        let subtitle: DownloadManifestSubtitle
        let url: URL
    }

    private struct SubtitleDescriptor {
        let trackID: String
        let source: SubtitleSource
        let codec: String?
        let language: String?
        let label: String?
        let isForced: Bool
        let isHearingImpaired: Bool
        let url: String?
        let streamIndex: Int?
        let isNativelySelectable: Bool
        let storedSubtitleID: String?
    }

    private static func makeInventory(
        _ data: OfflinePlaybackData, embeddedSubtitles: [OfflineEmbeddedSubtitle]
    ) -> [SubtitleTrack] {
        let assets = data.subtitles.enumerated().map { offset, pair in
            ManifestSubtitleAsset(
                offset: offset, subtitle: pair.subtitle, url: pair.url)
        }
        var descriptors: [SubtitleDescriptor] = []
        for asset in assets where asset.subtitle.sourceKind == .external {
            descriptors.append(manifestDescriptor(asset, source: .external))
        }
        for asset in assets where asset.subtitle.sourceKind == .embedded {
            descriptors.append(manifestDescriptor(asset, source: .embedded))
        }
        descriptors += embeddedSubtitles.map(embeddedDescriptor)
        for asset in assets where asset.subtitle.sourceKind == .downloaded {
            descriptors.append(manifestDescriptor(asset, source: .downloaded))
        }
        return descriptors.enumerated().map { index, descriptor in
            makeTrack(descriptor, combinedIndex: index)
        }
    }

    private static func manifestDescriptor(
        _ asset: ManifestSubtitleAsset, source: SubtitleSource
    ) -> SubtitleDescriptor {
        SubtitleDescriptor(
            trackID: "offline:asset:\(asset.offset)",
            source: source,
            codec: asset.subtitle.format,
            language: asset.subtitle.language,
            label: asset.subtitle.displayTitle,
            isForced: asset.subtitle.forced,
            isHearingImpaired: asset.subtitle.hearingImpaired,
            url: asset.url.absoluteString,
            streamIndex: nil,
            isNativelySelectable: false,
            storedSubtitleID: asset.subtitle.storedSubtitleID)
    }

    private static func embeddedDescriptor(
        _ embedded: OfflineEmbeddedSubtitle
    ) -> SubtitleDescriptor {
        SubtitleDescriptor(
            trackID: "offline:embedded:\(embedded.streamIndex)",
            source: .embedded,
            codec: embedded.codec,
            language: embedded.language,
            label: embedded.label,
            isForced: embedded.isForced,
            isHearingImpaired: embedded.isHearingImpaired,
            url: nil,
            streamIndex: embedded.streamIndex,
            isNativelySelectable: true,
            storedSubtitleID: nil)
    }

    private static func makeTrack(
        _ descriptor: SubtitleDescriptor, combinedIndex: Int
    ) -> SubtitleTrack {
        SubtitleTrack(
            trackID: descriptor.trackID,
            combinedIndex: combinedIndex,
            source: descriptor.source,
            codec: descriptor.codec?.isEmpty == false ? descriptor.codec : nil,
            language: descriptor.language?.isEmpty == false ? descriptor.language : nil,
            label: descriptor.label,
            isForced: descriptor.isForced,
            isDefault: false,
            isHearingImpaired: descriptor.isHearingImpaired,
            delivery: .sidecar,
            url: descriptor.url,
            fontBundleURL: nil,
            streamIndex: descriptor.streamIndex,
            containerTrackID: nil,
            isNativelySelectable: descriptor.isNativelySelectable,
            hlsRendition: nil,
            isUnplayable: false,
            storedSubtitleID: descriptor.storedSubtitleID)
    }

    private static func makeSource(manifest: DownloadManifest, fileID: Int) -> MediaSource {
        MediaSource(
            mediaFileID: fileID,
            container: manifest.container.isEmpty ? nil : manifest.container,
            videoCodec: manifest.codecVideo.isEmpty ? nil : manifest.codecVideo,
            width: nil,
            height: nil,
            bitrateKbps: nil,
            dynamicRange: manifest.hdr ? "hdr10" : nil,
            durationSeconds: manifest.durationSeconds > 0 ? manifest.durationSeconds : nil)
    }

}

private nonisolated extension OfflinePlaybackData {
    var playbackBackdropURL: URL? { backdropURL ?? posterURL }

    var playbackArtwork: PlaybackArtwork? {
        guard let url = posterURL ?? backdropURL else { return nil }
        return PlaybackArtwork(url: url, kind: posterURL != nil ? .poster : .backdrop)
    }
}

extension OfflinePlaybackBuilder {
    static func selectedAudioTrack(
        fileID: Int, manifest: DownloadManifest
    ) -> TrackIdentity? {
        guard let index = manifest.selectedAudioTrackIndex, index >= 0,
              manifest.audioTracks.isEmpty || manifest.audioTracks.indices.contains(index)
        else { return nil }
        return TrackIdentity(id: "file:\(fileID):audio:\(index)", index: index)
    }
}
