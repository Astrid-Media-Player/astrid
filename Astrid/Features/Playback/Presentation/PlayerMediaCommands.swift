//
//  PlayerMediaCommands.swift
//  Astrid
//

import Foundation

/// The transport commands beyond play, pause and seek that the media keys,
/// headphones and Now Playing can offer for what is on.
struct PlayerMediaCommands: Equatable {
    var goesToPrevious = false
    var goesToNext = false
    /// Skip intervals in seconds, or nil when episodes take their place.
    var skipBack: Double?
    var skipForward: Double?
    var speeds: [Double] = []

    init() {}

    /// Now Playing has room for one pair beside play. An episode in a season
    /// gets previous and next, everything else gets the skip intervals.
    @MainActor
    init(_ model: PlayerModel) {
        if model.previousEpisode != nil || model.nextEpisode != nil {
            goesToPrevious = model.canGoToPreviousEpisode
            goesToNext = model.canGoToNextEpisode
        } else {
            skipBack = model.skipBackSeconds
            skipForward = model.skipForwardSeconds
        }
        speeds = model.speedChoices
    }
}

extension PlayerSession {
    /// Offers the commands that suit the title now, and again when its episodes
    /// or intervals change. Stops with the Now Playing entry.
    func offerMediaCommands() {
        guard !finished else { return }
        let commands = withObservationTracking {
            PlayerMediaCommands(model)
        } onChange: { [weak self] in
            // Observation fires before the change lands.
            Task { @MainActor [weak self] in self?.offerMediaCommands() }
        }
        nowPlaying.offer(commands)
    }
}
