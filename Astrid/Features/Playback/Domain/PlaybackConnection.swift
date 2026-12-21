//
//  PlaybackConnection.swift
//  Astrid
//

import Foundation

/// What `GET /api/v2/playback/connection` answers for this device on the
/// connection the request arrives on (`playback-api.md` "Buffering quality",
/// design doc "Connection speed test").
///
/// The server holds the learned limit and the latest speed reading per device
/// and connection (local, remote, provider, direct); the client reads them,
/// judges whether they are current against `bandwidth_probe_max_age_seconds`,
/// and never computes the budget itself.
nonisolated struct PlaybackConnection: Equatable, Sendable {
    /// `local`, `remote`, or `provider:<name>`.
    let connection: String
    let probe: PlaybackProbeReading?
    let playbackSample: PlaybackSampleReading?
    let learnedLimit: PlaybackLearnedLimit?
    /// The server's computed Auto budget: 80 % of the lower of the reading
    /// and the unexpired limit, then capped by the administrator limit.
    let autoBudgetKbps: Int?
    /// With `connection_recovery_v1`: when an automatic quick test may next
    /// try to clear a first-strike learned limit.
    let retestAfter: String?

    var isLocal: Bool { connection == "local" }
}

/// The latest speed test the server kept (`probe`).
nonisolated struct PlaybackProbeReading: Equatable, Sendable {
    let kbps: Int
    let lowerBound: Bool
    let measuredAt: String
    let transport: String?
}

/// The best recent playback throughput, a lower bound on the link.
nonisolated struct PlaybackSampleReading: Equatable, Sendable {
    let kbps: Int
    let measuredAt: String
}

/// The learned limit that lowers Auto on this connection until it expires.
nonisolated struct PlaybackLearnedLimit: Equatable, Sendable {
    let kbps: Int
    let observedAt: String
    let expiresAt: String
}

/// A speed test result to `POST /api/v2/playback/bandwidth-probe/results`.
nonisolated struct BandwidthProbeResult: Equatable, Sendable {
    let kbps: Int
    let bytes: Int64
    let durationMilliseconds: Int
    /// `wifi`, `ethernet`, `cellular` or `other`.
    let transport: String
    /// The test proved only that the link carries at least `kbps` (a quick
    /// test that reached its target).
    let lowerBound: Bool
    /// The viewer started this test with "Test speed", never the automatic one.
    let manual: Bool
    /// `Silo-Connection-Receipt` header of the probe response, when present.
    let connectionReceipt: String?

    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "kbps": kbps,
            "bytes": Int(bytes),
            "duration_ms": durationMilliseconds,
            "transport": transport,
            "lower_bound": lowerBound,
            "manual": manual
        ]
        if let connectionReceipt, !connectionReceipt.isEmpty {
            body["connection_receipt"] = connectionReceipt
        }
        return body
    }
}

/// Decodes the connection body, keeping what the client acts on.
nonisolated enum PlaybackConnectionDecoder {
    static func decode(_ data: Data) throws -> PlaybackConnection {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PlaybackContractError.notAnObject
        }
        let probe = (root["probe"] as? [String: Any]).flatMap { object -> PlaybackProbeReading? in
            guard let kbps = (object["kbps"] as? NSNumber)?.intValue else { return nil }
            return PlaybackProbeReading(
                kbps: kbps,
                lowerBound: object["lower_bound"] as? Bool ?? false,
                measuredAt: object["measured_at"] as? String ?? "",
                transport: object["transport"] as? String)
        }
        let sample = (root["playback_sample"] as? [String: Any]).flatMap { object -> PlaybackSampleReading? in
            guard let kbps = (object["kbps"] as? NSNumber)?.intValue else { return nil }
            return PlaybackSampleReading(kbps: kbps, measuredAt: object["measured_at"] as? String ?? "")
        }
        let limit = (root["learned_limit"] as? [String: Any]).flatMap { object -> PlaybackLearnedLimit? in
            guard let kbps = (object["kbps"] as? NSNumber)?.intValue else { return nil }
            return PlaybackLearnedLimit(
                kbps: kbps,
                observedAt: object["observed_at"] as? String ?? "",
                expiresAt: object["expires_at"] as? String ?? "")
        }
        return PlaybackConnection(
            connection: root["connection"] as? String ?? "unknown",
            probe: probe,
            playbackSample: sample,
            learnedLimit: limit,
            autoBudgetKbps: (root["auto_budget_kbps"] as? NSNumber)?.intValue,
            retestAfter: root["retest_after"] as? String)
    }
}

/// The server's quick speed test on the media path, per the design doc
/// "Measuring": 500 milliseconds windows from the first byte, window 0 is TCP ramp-up
/// and never counts, stop when the target is reached (quick) or at the budget.
///
/// Kept pure so the arithmetic is testable against the documented cases.
nonisolated struct BandwidthProbeMeasurement: Equatable, Sendable {
    /// Bytes received in one 500 milliseconds window since the first byte.
    struct Window: Equatable, Sendable {
        let index: Int
        var bytes: Int64
    }

    static let windowMilliseconds = 500

    /// The settled rate over the last `windows` complete windows after window 0
    /// (`floor(bytes × 8 / (windows × 500))`), when the window count is met.
    static func settledRate(windows: [Window], windowCount: Int, seconds: Double) -> Int? {
        // A window is complete when its 500 milliseconds elapsed since the first byte.
        let completed = windows.filter { $0.index >= 1 && Double($0.index + 1) * Double(windowMilliseconds) <= seconds * 1000 + 0.5 }
        guard completed.count >= windowCount else { return nil }
        let used = completed.suffix(windowCount)
        let bytes = used.reduce(Int64(0)) { $0 + $1.bytes }
        let milliseconds = windowCount * windowMilliseconds
        return Int(bytes * 8 / Int64(milliseconds))
    }

    /// A window's rate: `floor(bytes × 8 / 500)`.
    static func windowRate(_ window: Window) -> Int {
        Int(window.bytes * 8 / Int64(windowMilliseconds))
    }
}
