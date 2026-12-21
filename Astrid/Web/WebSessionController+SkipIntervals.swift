//
//  WebSessionController+SkipIntervals.swift
//  Astrid
//

import Foundation

extension WebSessionController {
    /// A viewer can change the skip intervals while the player is minimised;
    /// the Skip Back glyph and labels follow at once.
    func adoptSkipIntervals(from model: AccountPreferencesModel) {
        guard let player = playback.model, model === preferencesModel else { return }
        let items = model.preferences?.groups.flatMap(\.items) ?? []
        func value(_ key: String) -> Double? {
            items.first(where: { $0.key == key })?.value.numberValue
        }
        player.update(skipIntervals: PlaybackSkipIntervals.resolved(
            backSeconds: value("player.video_skip_back_seconds"),
            forwardSeconds: value("player.video_skip_forward_seconds")))
    }
}
