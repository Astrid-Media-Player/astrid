//
//  WebSessionController+PlaybackSource.swift
//  Astrid
//
//  Wires the native PlaybackSourceResolver to the controller and implements
//  the one source-aware start workflow used by Continue Watching, title Play,
//  downloaded playback and episode continuation.
//

import Foundation
import SwiftData

extension WebSessionController {
    func configurePlaybackSourceResolver() {
        let resolver = playbackSourceResolver
        resolver.downloadManager = { [weak self] in self?.makeDownloadsManagerIfNeeded() }
        resolver.streamClient = { [weak self] in
            self?.playback.playbackStartClient ?? HomeClient()
        }
        resolver.capabilityProbe = { [weak self] in self?.playbackCapabilityProbe }
        resolver.modelContainer = { [weak self] in self?.modelContext.container }
        resolver.serverUnavailable = { [weak self] in self?.isServerUnavailable ?? false }
        resolver.navigationReader = { [weak self] in
            self?.playback.episodeNavigationReader ?? HomeClient()
        }
        resolver.scopeProvider = { [weak self] in await self?.scope() }
        playback.sourceResolver = resolver
        playback.onServerUnreachable = { [weak self] in
            guard let self, self.interruption.isWatchingAvailability else { return }
            self.interruption.monitor?.observeUnreachableFailure()
        }
        playback.onPlaybackProgress = { [weak self] request, position, duration in
            self?.mirrorPlaybackProgress(request: request, position: position, duration: duration)
        }
    }

    /// Streamed playback of a downloaded item writes its position into the
    /// same local row the offline copy uses, without queueing a redundant
    /// syncProgress write. Watched state follows the session's final sample.
    func mirrorPlaybackProgress(
        request: PlaybackRequest, position: Double, duration: Double
    ) {
        if let book = request.watch.audiobookTimeline, book.parts.count > 1,
           let part = book.parts.first(where: { $0.fileID == request.startRequest.fileID }),
           let total = book.duration, let length = part.duration {
            guard let manager = playbackSourceResolver.downloadManager(),
                  manager.profileID == request.scope.profileID,
                  manager.serverURL == request.scope.baseURL.absoluteString else { return }
            manager.queueProgress(
                mediaItemID: request.itemID, positionSeconds: part.offset + min(max(position, 0), length),
                durationSeconds: total, immediate: true)
            return
        }
        // The row holds a position in the downloaded file. A part's end written
        // there could later sync as the end of the whole title.
        guard !request.isOfflinePlayback,
              !(request.startRequest.usesItemTimeline && request.watch.hasVideoParts),
              let manager = playbackSourceResolver.downloadManager(),
              manager.records.contains(where: {
                  $0.episodeID == request.itemID || ($0.episodeID == nil && $0.contentID == request.itemID)
              }) else { return }
        manager.mirrorPlaybackProgress(
            mediaItemID: request.itemID, positionSeconds: position, durationSeconds: duration)
    }

    /// Source-aware start used by every user-initiated playback entry point.
    /// Automatic resolution keeps a valid downloaded copy as the default;
    /// explicit server playback overrides it; both share the resume prompt,
    /// progress and playback initiation workflow.
    func startResolvedPlayback(
        itemID: String,
        preference: PlaybackSourcePreference,
        requiredDownloadID: String? = nil,
        chapterIndex: Int? = nil,
        resumeChapter: Bool = false,
        fromBeginning: Bool = false,
        queue: [String]? = nil,
        tracks: TitleTrackChoice? = nil,
        fallbackStartPosition: Double? = nil,
        automaticStarts: Int = 0,
        offerResumePrompt: Bool = true,
        isEpisodePlay: Bool = false,
        restorePlayingNextFor sourceModel: PlayerModel? = nil
    ) async {
        // Only the newest request may prompt, fail or play.
        guard let request = playbackClaim.claimResolution(isAutomatic: automaticStarts > 0) else {
            sourceModel?.restorePlayingNext()
            return
        }
        let requestedAt = automaticStarts > 0 ? nil : nowSeconds()
        resumePrompt = nil
        do {
            let origin = try await playbackSourceResolver.resolveOrigin(
                itemID: itemID, preference: preference,
                requiredDownloadID: requiredDownloadID)
            guard playbackClaim.current == request else { return }
            playbackClaim.resolved(request)
            guard sourceModel == nil || playback.model === sourceModel else { return }
            switch origin {
            case .local(let local, let localResume):
                let prompt = ResumePrompt(
                    itemID: local.data.mediaItemID, scope: local.scope,
                    watch: OfflinePlaybackBuilder.offlineWatch(data: local.data),
                    position: localResume ?? fallbackLocalPosition(fallbackStartPosition, for: local),
                    queue: queue ?? playbackSourceResolver.localQueue(for: local), tracks: tracks,
                    offlineDownloadID: local.downloadID)
                await startLocal(
                    local, prompt: prompt,
                    fromBeginning: fromBeginning && !(isEpisodePlay && prompt.position != nil),
                    automaticStarts: automaticStarts, offerResumePrompt: offerResumePrompt)
            case .server(let scope, let watch, let serverResume, let localAuthoritative, let positionFileID):
                let resume = try watch.openingPosition(
                    chapter: chapterIndex, resumeChapter: resumeChapter, serverResume: serverResume, localAuthoritative: localAuthoritative,
                    fallback: fallbackStartPosition)
                let fromBeginning = fromBeginning && !(isEpisodePlay && resume != nil)
                if offerResumePrompt, !watch.isAudiobook, !fromBeginning, let position = resume {
                    presentResumePrompt(
                        itemID: itemID, scope: scope, watch: watch,
                        position: position, queue: queue ?? [itemID], tracks: tracks,
                        positionFileID: positionFileID)
                    return
                }
                let start: Double? = fromBeginning || (localAuthoritative && resume == nil) ? 0 : resume
                let prompt = ResumePrompt(
                    itemID: itemID, scope: scope, watch: watch, position: nil,
                    queue: queue ?? [itemID], tracks: tracks,
                    positionFileID: fromBeginning || chapterIndex != nil ? nil : positionFileID)
                await startPlayback(
                    prompt, startPosition: start, queue: queue ?? [itemID],
                    automaticStarts: automaticStarts, requestedAt: requestedAt)
            }
        } catch {
            guard playbackClaim.current == request else { return }
            playbackClaim.resolved(request)
            guard sourceModel == nil || playback.model === sourceModel else { return }
            sourceModel?.restorePlayingNext()
            noteUnreachableFailure(error)
            let message: String
            if let sourceError = error as? PlaybackSourceError {
                message = sourceError.message
            } else {
                message = Self.startFailureMessage(for: error)
            }
            emitPlaybackFailure(message, itemID: itemID)
        }
    }

    /// The server's position, when this Mac has none of its own for the file.
    private func fallbackLocalPosition(_ position: Double?, for local: LocalDownloadPlayback) -> Double? {
        local.manager.localProgress(for: local.data.mediaItemID) == nil ? position : nil
    }

    private func startLocal(
        _ local: LocalDownloadPlayback, prompt: ResumePrompt, fromBeginning: Bool,
        automaticStarts: Int, offerResumePrompt: Bool
    ) async {
        if offerResumePrompt, !fromBeginning, let position = prompt.position {
            presentResumePrompt(
                itemID: prompt.itemID, scope: prompt.scope, watch: prompt.watch,
                position: position, queue: prompt.queue, tracks: prompt.tracks,
                offlineDownloadID: prompt.offlineDownloadID)
            return
        }
        await startOfflinePlayback(
            local: local, startPosition: fromBeginning ? 0 : prompt.position, queue: prompt.queue,
            automaticStarts: automaticStarts)
    }

    /// Maps an optional bridge `"source"` field (`local`/`server`) to the
    /// resolver preference. Absent means automatic (local-first).
    func playbackSourcePreference(_ raw: String?) throws -> PlaybackSourcePreference {
        guard let raw else { return .automatic }
        switch raw {
        case "server": return .server
        case "local": return .local
        case "automatic": return .automatic
        default:
            throw WebBridgeError.invalidPayload("\"source\" must be \"server\" or \"local\"")
        }
    }
}
