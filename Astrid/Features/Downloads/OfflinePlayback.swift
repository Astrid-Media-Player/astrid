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

    var isEpisode: Bool { kind == "episode" || episodeID != nil }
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
            resumePosition: localResumePosition(mediaItemID: mediaItemID, duration: manifest.durationSeconds))
    }

    private func localResumePosition(mediaItemID: String, duration: Double) -> Double {
        let serverURL = serverURL
        let profileID = profileID
        let descriptor = FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID && $0.mediaItemID == mediaItemID
            })
        guard let row = (try? modelContext.fetch(descriptor))?.first, row.durationMs > 0 else { return 0 }
        let position = Double(row.positionMs) / 1000
        return PlaybackResumePoint.position(position, duration: duration) ?? 0
    }
}

extension PlayerSession {
    /// Local offline playback: no server playback session exists; progress is
    /// queued locally and replans are local no-ops.
    var isOffline: Bool { transport is OfflinePlaybackTransport }
}

/// A transport for local playback: no server session exists, and progress
/// samples are written to the offline queue instead of the playback API.
nonisolated final class OfflinePlaybackTransport: PlaybackTransport, @unchecked Sendable {
    let plan: PlaybackPlan
    private let onProgress: @Sendable (Double, Bool) -> Void

    init(plan: PlaybackPlan, onProgress: @escaping @Sendable (Double, Bool) -> Void) {
        self.plan = plan
        self.onProgress = onProgress
    }

    func capabilities() async throws -> PlaybackCapabilities {
        throw PlaybackTransportError.unavailable
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        .playable(plan)
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        .playable(plan)
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        onProgress(sample.positionSeconds, false)
        return .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        if let final = request.finalSample { onProgress(final.positionSeconds, true) }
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
        data: OfflinePlaybackData, manager: DownloadManager, scope: ProfileScope
    ) -> PlaybackRequest {
        let manifest = data.manifest
        let plan = makePlan(data)
        let duration = manifest.durationSeconds
        let mediaItemID = data.mediaItemID
        let transport = OfflinePlaybackTransport(plan: plan) { [weak manager] position, immediate in
            Task { @MainActor in
                manager?.queueProgress(
                    mediaItemID: mediaItemID, positionSeconds: position, durationSeconds: duration,
                    immediate: immediate)
            }
        }
        let probe = PlaybackCapabilityProbe.forThisMac(screen: NSScreen.main)
        let start = makeStartRequest(data: data, scope: scope, probe: probe)
        return PlaybackRequest(
            startRequest: start,
            mediaBaseURL: URL(string: manager.serverURL) ?? URL(fileURLWithPath: "/"),
            title: data.title,
            subtitle: data.subtitle,
            seriesTitle: manifest.seriesTitle?.isEmpty == false ? manifest.seriesTitle : nil,
            scope: scope,
            watch: offlineWatch(data: data),
            year: manifest.year,
            itemID: data.mediaItemID,
            seriesID: data.episodeID != nil ? data.contentID : manifest.seriesID,
            seasonNumber: manifest.seasonNumber,
            episodeNumber: manifest.episodeNumber,
            queue: [data.mediaItemID],
            backdropURL: nil,
            artwork: nil,
            audioTracks: manifest.audioTracks.map { track in
                WatchAudioTrack(
                    codec: track.codec, language: track.language, title: track.title,
                    embeddedTitle: nil, isDefault: track.isDefault, channels: track.channels)
            },
            effectiveAudioTrackIndex: manifest.selectedAudioTrackIndex,
            preferredSubtitleLanguage: nil,
            initialSubtitlePreference: nil,
            subtitleAppearance: WebSubtitleAppearance(
                appearance: .default, brightness: .default,
                appearanceScope: "unavailable", brightnessScope: "unavailable"),
            subtitleSyncSeconds: 0,
            episodeSpoilers: .off,
            autoPlayNext: false,
            prompts: PlaybackPromptSettings(nextUpEnabled: false),
            skipIntervals: .standard,
            timeFormat: .auto,
            transport: transport,
            installationID: "offline",
            serverFeatures: [],
            capabilityProbe: nil,
            mixesOriginalToStereo: false,
            titleTracks: nil)
    }

    private static func makeStartRequest(
        data: OfflinePlaybackData, scope: ProfileScope, probe: PlaybackCapabilityProbe
    ) -> StartRequest {
        StartRequest(
            installationID: "offline",
            fileID: Int(data.manifest.mediaFileID) ?? 0,
            profileID: scope.profileID,
            playbackAttemptID: UUID().uuidString.lowercased(),
            clientFeatures: [],
            qualityPreference: "auto",
            subtitleFidelityPreference: .preserve,
            startPositionSeconds: data.resumePosition,
            progressPersistence: .client,
            audioTrack: nil,
            subtitleTrack: nil,
            metered: nil,
            bandwidthEstimateKbps: nil,
            bandwidthEstimateSource: nil,
            capabilities: probe.capabilities(server: nil),
            playbackContext: probe.context(server: nil))
    }

    private static func offlineWatch(data: OfflinePlaybackData) -> WatchState {
        let manifest = data.manifest
        return WatchState(
            contentID: data.mediaItemID,
            isEpisode: data.isEpisode,
            title: data.title,
            seriesTitle: manifest.seriesTitle ?? "",
            year: manifest.year,
            seriesID: data.episodeID != nil ? data.contentID : manifest.seriesID,
            seasonNumber: manifest.seasonNumber,
            episodeNumber: manifest.episodeNumber,
            versions: [],
            backdropURL: nil,
            posterURL: nil,
            userData: nil,
            effectiveSubtitleLanguage: nil,
            hasSubtitleLanguagePreference: false,
            effectiveSubtitleMode: nil,
            effectiveShowForcedSubtitles: nil,
            effectiveSubtitleSignature: nil)
    }

    private static func makePlan(_ data: OfflinePlaybackData) -> PlaybackPlan {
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
                playerStartSeconds: data.resumePosition,
                timelineOffsetSeconds: 0,
                canSeekAnywhere: true,
                seekRestoration: .playerPosition,
                seekWindowStartSeconds: nil,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: nil, subtitle: nil),
            effectiveRecipe: nil,
            claims: nil,
            subtitle: SubtitleDecision(
                mode: .off, trackID: nil, artifact: nil, embedded: nil,
                hlsRendition: nil, inventory: makeInventory(data)),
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

    private static func makeInventory(_ data: OfflinePlaybackData) -> [SubtitleTrack] {
        data.subtitles.enumerated().map { index, pair in
            SubtitleTrack(
                trackID: "offline:\(index)",
                combinedIndex: index,
                source: pair.subtitle.external ? .external : .downloaded,
                codec: pair.subtitle.format,
                language: pair.subtitle.language.isEmpty ? nil : pair.subtitle.language,
                label: pair.subtitle.title,
                isForced: pair.subtitle.forced,
                isDefault: false,
                isHearingImpaired: pair.subtitle.hearingImpaired,
                delivery: .sidecar,
                url: pair.url.absoluteString,
                fontBundleURL: nil,
                streamIndex: nil,
                containerTrackID: nil,
                isNativelySelectable: false,
                hlsRendition: nil,
                isUnplayable: false,
                storedSubtitleID: nil)
        }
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
