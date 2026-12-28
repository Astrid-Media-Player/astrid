//
//  WebSessionController+OfflinePlayback.swift
//  Astrid
//
//  Starts local playback for a completed download with the cached subtitle
//  preferences and no server playback session or network request. Source
//  selection and request building are shared with streamed playback through
//  PlaybackSourceResolver.
//

import AppKit
import Foundation

/// Which source a downloaded playback request should play from. `local`
/// keeps the downloaded copy as the default; `server` is an explicit override.
nonisolated enum DownloadPlaybackSource: String, Sendable {
    case local
    case server
}

extension WebSessionController {
    // MARK: - Offline playback

    /// Starts local playback for a completed download. A meaningful locally
    /// saved position raises the same Resume Watching prompt as streamed
    /// playback; answering it starts this downloaded file at the chosen
    /// position, without contacting Silo.
    func playOfflineDownload(_ downloadID: String) async {
        playbackClaim.claim()
        resumePrompt = nil
        guard let local = loadLocalDownload(downloadID) else { return }
        if let position = local.data.savedResumePosition {
            presentResumePrompt(
                itemID: local.data.mediaItemID, scope: local.scope,
                watch: OfflinePlaybackBuilder.offlineWatch(data: local.data),
                position: position, queue: playbackSourceResolver.localQueue(for: local),
                offlineDownloadID: downloadID)
            return
        }
        await startOfflinePlayback(local: local, startPosition: 0, queue: nil)
    }

    /// Explicitly plays the downloaded item from Silo instead of the local
    /// copy. Reuses the ordinary streamed start, including the shared Resume
    /// Watching prompt, merged progress and server progress reporting.
    func playDownloadFromServer(_ downloadID: String) async {
        let title = makeDownloadsManagerIfNeeded()?.storedRecord(downloadID)?.title
        guard let manager = makeDownloadsManagerIfNeeded(),
              let record = manager.storedRecord(downloadID),
              record.isPlayable,
              playbackSourceResolver.localDownload(downloadID: downloadID) != nil else {
            emitPlaybackFailure(
                playbackSourceResolver.localDownloadMissingMessage(downloadID: downloadID), title: title)
            return
        }
        guard !isServerUnavailable else {
            emitPlaybackFailure(
                L10n.string("The server isn't reachable right now. Play from the server needs a connection."),
                title: title)
            return
        }
        resumePrompt = nil
        await startResolvedPlayback(
            itemID: record.episodeID ?? record.contentID,
            preference: .server,
            requiredDownloadID: downloadID)
    }

    /// Answers a shared resume prompt for a downloaded file: Resume uses the
    /// prompt's saved position, Start over uses zero, and both play locally.
    func startOfflinePlayback(
        downloadID: String, startPosition: Double?, queue: [String]? = nil
    ) async {
        resumePrompt = nil
        guard let local = loadLocalDownload(downloadID) else { return }
        await startOfflinePlayback(local: local, startPosition: startPosition, queue: queue)
    }

    private func loadLocalDownload(_ downloadID: String) -> LocalDownloadPlayback? {
        guard let manager = makeDownloadsManagerIfNeeded() else {
            emitPlaybackFailure(L10n.string("The downloaded file is missing. Download it again."))
            return nil
        }
        let title = manager.storedRecord(downloadID)?.title
        guard manager.isStorageAvailable else {
            emitPlaybackFailure(
                manager.storageIssue ?? L10n.string("The download folder isn't available."), title: title)
            return nil
        }
        guard let local = playbackSourceResolver.localDownload(downloadID: downloadID) else {
            emitPlaybackFailure(
                playbackSourceResolver.localDownloadMissingMessage(downloadID: downloadID), title: title)
            return nil
        }
        return local
    }

    func startOfflinePlayback(
        local: LocalDownloadPlayback, startPosition: Double?, queue: [String]?,
        automaticStarts: Int = 0
    ) async {
        playbackClaim.claim()
        let request = playbackSourceResolver.makeLocalRequest(
            local, startPosition: startPosition, queue: queue)
        if let offlinePlaybackStartHandler {
            await offlinePlaybackStartHandler(request)
            return
        }
        _ = playback.prepare(
            watch: request.watch, itemID: request.itemID, scope: local.scope, offline: true)
        let presented = await playback.start(
            request, relativeTo: offlineHostWindow(), automaticStarts: automaticStarts)
        // Local playback must never continue behind an inaccessible player.
        // If startup was superseded by another request, leave the newer one
        // alone; if this request is still the stage's owner but unpresentable,
        // end it and report the failure.
        if presented == nil, playback.session?.isOffline == true {
            _ = terminateUnpresentedPlayerIfNeeded(
                failureMessage: L10n.string("The downloaded file could not be played."))
            return
        }
        guard presented != nil else { return }
        _ = terminateUnpresentedPlayerIfNeeded(
            failureMessage: L10n.string("The downloaded file could not be played."))
    }

    /// The visible window that hosts the player overlay. `keyWindow` is
    /// preferred so full screen and PiP target the active window; a visible
    /// main window is the fallback when no window is key (for example during
    /// an offline launch from an alert or a background activation).
    private func offlineHostWindow() -> NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible)
    }
}
