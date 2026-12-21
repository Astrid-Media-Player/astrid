//
//  PlaybackProgressReporter.swift
//  Astrid
//

import Foundation

/// Owns the session's progress sample sequence and its retry rules.
///
/// Progress reports are not merely bookkeeping: they are the only heartbeat the
/// server has for a paused session, and a session with no progress for 45
/// seconds may be ended (protocol §2.5). The cadence is therefore a contract.
///
/// The sequence is allocated here, once per sample, and never reused for a
/// different payload: a reused sequence with different contents is a
/// `409 progress_conflict` that the server treats as a client bug (§2.6).
nonisolated struct PlaybackProgressReporter: Sendable {
    /// Documented cadence: leaves room for several lost reports inside the
    /// server's 45-second window.
    static let intervalSeconds: Double = 10

    private let installationID: String
    private var sequence: Int64 = 0
    /// The sample most recently allocated, so a retry sends the *same* payload
    /// under the same sequence rather than burning a new one.
    private var pendingSample: ProgressSample?

    init(installationID: String) {
        self.installationID = installationID
    }

    /// Allocates the next sample. Calling it again before a report succeeds
    /// resumes the pending sample rather than spending a sequence number.
    mutating func allocate(sourcePosition: Double, isPaused: Bool) -> ProgressSample {
        if let pending = pendingSample,
           pending.positionSeconds == sourcePosition, pending.isPaused == isPaused {
            return pending
        }
        sequence += 1
        let sample = ProgressSample(
            installationID: installationID,
            sequence: sequence,
            positionSeconds: sourcePosition,
            isPaused: isPaused)
        pendingSample = sample
        return sample
    }

    /// Sends a sample and returns what the server holds afterwards.
    ///
    /// `stale_sample` is not an error: another device or an earlier retry got
    /// there first, and the server's `accepted` value is the truth. Only a lost
    /// reply is retried, with the same sequence, because a replayed sample is
    /// applied again and the stored position stays consistent (§2.6).
    mutating func report(
        _ sample: ProgressSample,
        sessionID: String,
        using transport: PlaybackTransport
    ) async throws -> ProgressReceipt {
        let receipt = try await transport.reportProgress(sample, sessionID: sessionID)
        switch receipt {
        case .applied, .replayed:
            if pendingSample == sample { pendingSample = nil }
        case .staleSample(let accepted):
            // Adopt the server's sequence so the next sample outranks it, and
            // drop the superseded sample: retrying it could only be stale again.
            sequence = max(sequence, accepted.sequence)
            pendingSample = nil
        }
        return receipt
    }

    /// Folds a sent sample's receipt into the sequence state.
    ///
    /// Kept separate from sending so the reporter is never mutated across the
    /// network await: the sample is allocated, sent, then this is applied.
    mutating func note(_ receipt: ProgressReceipt) {
        switch receipt {
        case .applied, .replayed:
            pendingSample = nil
        case .staleSample(let accepted):
            // Adopt the server's sequence so the next sample outranks it.
            sequence = max(sequence, accepted.sequence)
            pendingSample = nil
        }
    }

    /// Whether a heartbeat is due, given the time of the last one.
    static func isHeartbeatDue(now: Double, lastReportAt: Double?) -> Bool {
        guard let lastReportAt else { return true }
        return now - lastReportAt >= intervalSeconds
    }
}
