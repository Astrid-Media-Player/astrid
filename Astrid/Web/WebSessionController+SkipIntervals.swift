//
//  WebSessionController+SkipIntervals.swift
//  Astrid
//

import Foundation

extension WebSessionController {
    /// A viewer can change the skip intervals while the player is minimised;
    /// the skip buttons and labels follow at once.
    func adoptSkipIntervals(from model: AccountPreferencesModel) {
        guard model === preferencesModel else { return }
        let items = model.preferences?.groups.flatMap(\.items) ?? []
        func value(_ key: String) -> Double? {
            items.first(where: { $0.key == key })?.value.numberValue
        }
        playback.update(skipIntervals: PlaybackSkipIntervals.resolved(
            backSeconds: value("player.video_skip_back_seconds"),
            forwardSeconds: value("player.video_skip_forward_seconds")))
    }

    /// A setting changed on any client. The event never carries the value, so
    /// an open player reads it again; the next playback reads its own. The rest
    /// of the interface follows once a burst of changes has settled.
    func handleUserSettingsChanged(_ change: UserSettingsChangedEvent) {
        scheduleSettingsRefresh(key: change.key)
        guard ["player.video_skip_back_seconds", "player.video_skip_forward_seconds"].contains(change.key) else { return }
        refreshOpenPlayerSkipIntervals()
    }

    func refreshOpenPlayerSkipIntervals() {
        guard playback.model != nil else { return }
        playback.refreshSkipIntervals()
    }
}
