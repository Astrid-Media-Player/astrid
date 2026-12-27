//
//  PlaybackResumePoint.swift
//  Astrid
//

import Foundation

/// The rule every title shares for offering a resume: a saved position is
/// offered only past a 30-second grace (a brief start is not something to
/// resume into), and not within 5 seconds of the end — that far in counts as
/// finished and starts over. The end guard applies only when the runtime is
/// known. This is the official Apple client's `PlaybackResumePoint`.
nonisolated enum PlaybackResumePoint {
    /// The position the resume prompt offers and Resume plays from, or nil
    /// when Play should start normally.
    static func position(_ position: Double?, duration: Double?) -> Double? {
        guard let position, position.isFinite, position > 30 else { return nil }
        if let duration, duration.isFinite, duration > 0, position >= duration - 5 {
            return nil
        }
        return position
    }

    /// A saved position as the prompt shows it: hours only when there are
    /// hours to show (`1:02:03`, `12:34`).
    static func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(saturating: seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}
