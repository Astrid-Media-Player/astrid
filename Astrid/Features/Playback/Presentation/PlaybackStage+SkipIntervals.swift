//
//  PlaybackStage+SkipIntervals.swift
//  Astrid
//
//  Keeps the acting profile's Silo skip intervals current for whatever the
//  player shows: a title, a TV channel, or a playback still being prepared.
//

import Foundation

@MainActor
extension PlaybackStage {
    /// Adopts intervals just read from, or written to, the server. An older
    /// read still in flight must not replace them.
    func update(skipIntervals: PlaybackSkipIntervals) {
        skipIntervalRead?.cancel()
        skipIntervalRead = nil
        self.skipIntervals = skipIntervals
        if currentRequest?.watch.isAudiobook != true { model?.update(skipIntervals: skipIntervals) }
    }

    /// Reads the intervals again. A failed read keeps the last known values.
    func refreshSkipIntervals() {
        skipIntervalRead?.cancel()
        skipIntervalRead = Task { [weak self] in
            guard let self, let scope = await self.profileScope?(),
                  let effective = try? await self.playbackStartClient.effectiveSettings(scope),
                  !Task.isCancelled else { return }
            self.update(skipIntervals: effective.videoSkipIntervals)
        }
    }

    /// A change that arrived while `request` was being prepared is newer than
    /// the settings the request read.
    func reconcileSkipIntervals(of request: inout PlaybackRequest, preparedWith known: PlaybackSkipIntervals) {
        if !request.watch.isAudiobook, skipIntervals != known { request.skipIntervals = skipIntervals }
    }

    /// Forgets what belonged to the departing profile.
    func resetProfilePreferences() {
        resetEpisodeSpoilers()
        update(skipIntervals: .standard)
    }
}
