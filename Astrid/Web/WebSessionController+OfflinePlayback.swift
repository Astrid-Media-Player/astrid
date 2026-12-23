//
//  WebSessionController+OfflinePlayback.swift
//  Astrid
//
//  Starts local playback for a completed download with the cached subtitle
//  preferences and no server playback session or network request.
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

    private struct OfflinePlaybackContext {
        let manager: DownloadManager
        let data: OfflinePlaybackData
        let scope: ProfileScope
        let preferences: OfflinePlaybackPreferences?
    }

    /// Starts local playback for a completed download. A meaningful locally
    /// saved position raises the same Resume Watching prompt as streamed
    /// playback; answering it starts this downloaded file at the chosen
    /// position, without contacting Silo.
    func playOfflineDownload(_ downloadID: String) async {
        resumePrompt = nil
        guard let context = loadOfflinePlaybackContext(downloadID) else { return }
        if let position = context.data.savedResumePosition {
            let watch = OfflinePlaybackBuilder.offlineWatch(data: context.data)
            presentResumePrompt(
                itemID: context.data.mediaItemID, scope: context.scope, watch: watch,
                position: position, queue: [context.data.mediaItemID],
                offlineDownloadID: downloadID)
            return
        }
        await startOfflinePlayback(context, startPosition: 0)
    }

    /// Explicitly plays the downloaded item from Silo instead of the local
    /// copy. Reuses the ordinary streamed start, including the shared Resume
    /// Watching prompt and server progress reporting.
    func playDownloadFromServer(_ downloadID: String) async {
        guard let manager = makeDownloadsManagerIfNeeded(),
              let record = manager.storedRecord(downloadID),
              record.isPlayable else {
            emitPlaybackFailure(L10n.string("The downloaded file is missing. Download it again."))
            return
        }
        guard !isServerUnavailable else {
            emitPlaybackFailure(
                L10n.string("The server isn't reachable right now. Play from the server needs a connection."))
            return
        }
        resumePrompt = nil
        play(record.episodeID ?? record.contentID)
    }

    /// Answers a shared resume prompt for a downloaded file: Resume uses the
    /// prompt's saved position, Start over uses zero, and both play locally.
    func startOfflinePlayback(downloadID: String, startPosition: Double?) async {
        resumePrompt = nil
        guard let context = loadOfflinePlaybackContext(downloadID) else { return }
        await startOfflinePlayback(context, startPosition: startPosition)
    }

    private func loadOfflinePlaybackContext(
        _ downloadID: String
    ) -> OfflinePlaybackContext? {
        guard let manager = makeDownloadsManagerIfNeeded() else {
            emitPlaybackFailure(L10n.string("The downloaded file is missing. Download it again."))
            return nil
        }
        guard manager.isStorageAvailable else {
            emitPlaybackFailure(
                manager.storageIssue ?? L10n.string("The download folder isn't available."))
            return nil
        }
        guard let data = manager.offlinePlaybackData(downloadID: downloadID) else {
            let message = manager.storedRecord(downloadID)?.phase == .missing
                ? L10n.string("The downloaded file was removed from this Mac. Download it again to watch offline.")
                : L10n.string("The downloaded file is missing. Download it again.")
            emitPlaybackFailure(message)
            return nil
        }
        // Local playback needs no server credentials; build the scope from the
        // manager itself so an unreachable server can never block the prompt or
        // the start, even if the account token needs refreshing.
        let base = URL(string: manager.serverURL) ?? URL(fileURLWithPath: "/")
        let scope = ProfileScope(
            baseURL: base, accessToken: "", profileID: manager.profileID, profileToken: nil)
        let preferences = OfflinePlaybackPreferencesStore().load(
            serverURL: manager.serverURL, profileID: manager.profileID)
        return OfflinePlaybackContext(
            manager: manager, data: data, scope: scope, preferences: preferences)
    }

    private func startOfflinePlayback(
        _ context: OfflinePlaybackContext, startPosition: Double?
    ) async {
        let request = OfflinePlaybackBuilder.makeRequest(
            data: context.data, manager: context.manager, scope: context.scope,
            preferences: context.preferences, startPosition: startPosition)
        if let offlinePlaybackStartHandler {
            await offlinePlaybackStartHandler(request)
            return
        }
        _ = playback.prepare(
            watch: request.watch, itemID: request.itemID, scope: context.scope, offline: true)
        let presented = await playback.start(request, relativeTo: offlineHostWindow())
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
