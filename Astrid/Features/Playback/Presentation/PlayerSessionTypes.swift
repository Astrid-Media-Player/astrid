//
//  PlayerSessionTypes.swift
//  Astrid
//

import Foundation

nonisolated enum PlaybackStartFailure: Equatable, Sendable {
    case refused(PlaybackTerminal)
    case transport(PlaybackTransportError)
}

nonisolated struct PendingQualityChange: Equatable, Sendable {
    let preference: String
    let learnedLimit: String?
}

/// How far letting go of the server session has got.
struct SessionRelease {
    /// The attempt's session was let go, so it is stopped only once.
    var isReleased = false
    /// The session Silo said is gone, which needs no stop.
    var lostSessionID: String?
    /// How many stops are still in flight, from any attempt.
    var pendingStops = 0
}

/// An audio switch the player was asked for and has not confirmed yet.
struct AudioSwitch {
    let planID: String
    let index: Int
    let task: Task<Void, Never>
}

/// The state of the overlay's subtitle document fetch.
nonisolated enum SubtitleArtifactLoadState: Equatable, Sendable {
    case idle
    case loading(url: String)
    /// The document parsed; `cues` is how many timed cues it carries.
    case loaded(url: String, cues: Int)
    case failed(url: String)
}

/// Wall-clock seconds on the reference date, the clock the stall accounting
/// and backoff arithmetic already use.
nonisolated func nowSeconds() -> Double { Date().timeIntervalSinceReferenceDate }
