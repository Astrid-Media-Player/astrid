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
        let loading = playback.prepare(watch: request.watch, itemID: request.itemID, scope: scope)
        do {
            await playback.start(request, relativeTo: NSApp.keyWindow)
        } catch {
            guard playback.model === loading else { return }
            playback.stop()
            emitPlaybackFailure(L10n.string("The downloaded file could not be played."))
        }
    }

}
