//
//  WebSessionController+OfflinePlayback.swift
//  Astrid
//
//  Starts local playback for a completed download with the cached subtitle
//  preferences and no server playback session or network request.
//

import AppKit
import Foundation

extension WebSessionController {
    // MARK: - Offline playback

    func playOfflineDownload(_ downloadID: String) async {
        guard let manager = makeDownloadsManagerIfNeeded() else {
            emitPlaybackFailure(L10n.string("The downloaded file is missing. Download it again."))
            return
        }
        guard manager.isStorageAvailable else {
            emitPlaybackFailure(
                manager.storageIssue ?? L10n.string("The download folder isn't available."))
            return
        }
        guard let data = manager.offlinePlaybackData(downloadID: downloadID) else {
            let message = manager.storedRecord(downloadID)?.phase == .missing
                ? L10n.string("The downloaded file was removed from this Mac. Download it again to watch offline.")
                : L10n.string("The downloaded file is missing. Download it again.")
            emitPlaybackFailure(message)
            return
        }
        let base = URL(string: manager.serverURL) ?? URL(fileURLWithPath: "/")
        let scope = await self.scope()
            ?? ProfileScope(baseURL: base, accessToken: "", profileID: manager.profileID, profileToken: nil)
        let preferences = OfflinePlaybackPreferencesStore().load(
            serverURL: manager.serverURL, profileID: manager.profileID)
        let request = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: manager, scope: scope, preferences: preferences)
        _ = playback.prepare(
            watch: request.watch, itemID: request.itemID, scope: scope, offline: true)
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
