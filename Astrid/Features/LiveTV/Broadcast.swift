//
//  Broadcast.swift
//  Astrid
//
//  Which version of a scheduled programme plays, and where the channel is in it
//  (`docs/tv-api.md`, "Playing a tuned channel"). Every version ends with the
//  slot, so one of another length is at another position.
//

import Foundation

/// What a TV channel has on air.
nonisolated struct Broadcast: Sendable {
    enum Selection: Equatable, Sendable {
        /// The viewer's saved quality among the versions that fill the slot.
        case preferred
        /// The file the schedule names, because the chosen one is gone.
        case scheduled
        /// The scheduled file and no other. A server that does not move the
        /// position with the version must not swap it.
        case pinned
    }

    /// Two versions this close in length fill the same slot.
    static let lengthTolerance: Double = 5

    let scheduledFileID: Int
    var selection = Selection.preferred
    /// Seconds into the scheduled file where the channel is at the moment of the call.
    let livePosition: @Sendable () -> Double

    /// The version to ask for, or nil when the profile may not open the scheduled file.
    func version(in watch: WatchState, quality: String?) -> PlayableVersion? {
        guard let scheduled = watch.version(scheduledFileID) else { return nil }
        guard selection == .preferred, let length = scheduled.knownDuration, scheduled.isSingleFile else { return scheduled }
        let filling = watch.versions.filter { version in
            guard version.fileID != nil, version.isSingleFile, version.editionKey == scheduled.editionKey,
                  let duration = version.knownDuration else { return false }
            return abs(duration - length) <= Self.lengthTolerance
        }
        return Self.best(of: filling, quality: quality) ?? scheduled
    }

    /// Where `version` joins the channel now.
    func startPosition(in version: PlayableVersion, of watch: WatchState) -> Double {
        max(0, livePosition() + watch.lengthDifference(of: version.knownDuration, from: scheduledFileID))
    }

    /// The server's order is its preference. The saved quality only caps it, and
    /// the closest version above the cap stands in when none is below it. A file
    /// of unknown resolution is a last resort.
    private static func best(of versions: [PlayableVersion], quality: String?) -> PlayableVersion? {
        let known = versions.compactMap { version in
            VideoResolutionName.rank(of: version.resolution).map { (version: version, rank: $0) }
        }
        guard let first = known.first else { return versions.first }
        guard let cap = quality.flatMap(VideoResolutionName.rank(of:)) else { return first.version }
        if let fitting = known.first(where: { $0.rank <= cap }) { return fitting.version }
        // `min` keeps the first of equals, so the server's order stands.
        return known.min { $0.rank < $1.rank }?.version
    }

    /// Whether the server moved the position with the version it put in place of
    /// `requested`. No capability says so: an older server leaves it as it was.
    static func isAligned(_ plan: PlaybackPlan, requested: Int, at start: Double?, in watch: WatchState) -> Bool {
        guard let start, plan.effectiveMediaFileID > 0, plan.effectiveMediaFileID != requested else { return true }
        let difference = watch.lengthDifference(of: watch.length(of: plan), from: requested)
        guard abs(difference) > lengthTolerance else { return true }
        let actual = plan.timeline.sourceStartSeconds
        return abs(actual - max(0, start + difference)) <= abs(actual - start)
    }
}

/// Where a channel is in the version on screen.
nonisolated struct ChannelClock {
    let playKey: Int
    var onAir: ChannelTuner.OnAir
    /// How much longer the version is than the scheduled file.
    private var shift: Double = 0
    /// A shorter version joined before its beginning was due starts at once, and
    /// stays this far ahead for as long as it plays.
    private var lead: Double = 0

    init(playKey: Int, onAir: ChannelTuner.OnAir) {
        self.playKey = playKey
        self.onAir = onAir
    }

    func position(at now: Date) -> Double { onAir.livePosition(at: now) + shift + lead }

    /// Another version came on.
    mutating func follow(shift: Double, at now: Date) {
        self.shift = shift
        lead = max(lead, -(onAir.livePosition(at: now) + shift))
    }
}

nonisolated extension WatchState {
    func version(_ fileID: Int) -> PlayableVersion? { versions.first { $0.fileID == fileID } }

    /// The length of the version a plan plays.
    func length(of plan: PlaybackPlan) -> Double? {
        version(plan.effectiveMediaFileID)?.knownDuration ?? plan.sourceDurationSeconds
    }

    /// How much longer a version is than the file `other`. Zero when either
    /// length is unknown: the server moves no position then.
    func lengthDifference(of length: Double?, from other: Int) -> Double {
        guard let length, length > 0, let base = version(other)?.knownDuration else { return 0 }
        return length - base
    }
}
