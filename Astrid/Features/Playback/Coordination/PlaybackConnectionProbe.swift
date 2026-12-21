//
//  PlaybackConnectionProbe.swift
//  Astrid
//

import Foundation

/// The connection-speed side of starting playback (`connection_speed_v1`,
/// design doc "Connection speed test"): read what the server holds for this
/// device and connection, run the automatic quick test only when nothing
/// current proves the link, report the result, and hand back the reading the
/// start may send as `bandwidth_estimate_kbps` with source `probe`.
///
/// The server owns the readings, the learned limit and the Auto budget. The
/// client never invents a reading: a test that failed to measure anything
/// reports nothing and sends no estimate, and the server plans from whatever
/// it already holds.
nonisolated struct PlaybackConnectionProbe: Sendable {
    /// What the start knows after the connection check.
    struct Resolution: Equatable, Sendable {
        let connection: PlaybackConnection?
        /// The reading the start may send: a probe result that proved the
        /// link (settled, or a lower bound at the target), or the server's
        /// current probe reading when it proves the link.
        let estimateKbps: Int?
    }

    /// Whether a timestamp is younger than `maxAgeSeconds` (when the server
    /// names a maximum age). An unparsable timestamp is not current.
    static func isCurrent(measuredAt: String, maxAgeSeconds: Int?, now: Date) -> Bool {
        guard let date = parseISO8601(measuredAt) else { return false }
        guard let maxAgeSeconds else { return true }
        let age = now.timeIntervalSince(date)
        return age >= -300 && age <= Double(maxAgeSeconds)
    }

    /// Whether a reading proves the link: a settled rate always does (it
    /// measured the link as it is), and a lower bound does only when it reaches
    /// the target the server names — or when there is no target to reach.
    static func provesLink(kbps: Int, lowerBound: Bool, targetKbps: Int?) -> Bool {
        guard lowerBound else { return true }
        if let targetKbps, targetKbps > 0 {
            return kbps >= targetKbps
        }
        return true
    }

    /// Whether the server's held probe or playback sample already proves the
    /// link on this connection.
    static func connectionProvesLink(
        _ connection: PlaybackConnection?,
        maxAgeSeconds: Int?,
        targetKbps: Int?,
        now: Date
    ) -> Bool {
        guard let connection else { return false }
        if let probe = connection.probe,
           isCurrent(measuredAt: probe.measuredAt, maxAgeSeconds: maxAgeSeconds, now: now),
           provesLink(kbps: probe.kbps, lowerBound: probe.lowerBound, targetKbps: targetKbps) {
            return true
        }
        if let sample = connection.playbackSample,
           isCurrent(measuredAt: sample.measuredAt, maxAgeSeconds: maxAgeSeconds, now: now),
           provesLink(kbps: sample.kbps, lowerBound: true, targetKbps: targetKbps) {
            return true
        }
        return false
    }

    /// Whether an automatic quick test should run before this start: the
    /// server offers the probe, automatic tests are on, the link is not
    /// proven, and a first-strike `retest_after` has not yet passed.
    ///
    /// When the server supplies `retest_after` it governs both ways, as in the
    /// official client: no probe before the deadline, and the link is due for
    /// one once the deadline has passed, even if a settled reading still
    /// exists from before the limit was learned. Otherwise a current reading
    /// that proves the link (a settled rate, or a lower bound reaching the
    /// target) means no test is due.
    static func shouldRunAutomaticProbe(
        server: PlaybackCapabilities,
        connection: PlaybackConnection?,
        now: Date
    ) -> Bool {
        guard server.has(.connectionSpeed),
              let probeURL = server.bandwidthProbeURL, !probeURL.isEmpty,
              server.bandwidthProbeAutomatic else { return false }
        if let retestAfter = connection?.retestAfter, let date = parseISO8601(retestAfter) {
            return date <= now
        }
        if connectionProvesLink(
            connection,
            maxAgeSeconds: server.bandwidthProbeMaxAgeSeconds,
            targetKbps: server.bandwidthProbeTargetKbps,
            now: now) {
            return false
        }
        return true
    }

    /// Reads the connection and, when due, runs the quick test and reports it.
    /// Never throws: a failed read or test leaves the start to the server's
    /// own reading.
    static func resolve(
        transport: PlaybackTransport,
        server: PlaybackCapabilities,
        now: Date = Date()
    ) async -> Resolution {
        guard server.has(.connectionSpeed) || server.has(.bufferingQuality) else {
            return Resolution(connection: nil, estimateKbps: nil)
        }
        var connection: PlaybackConnection?
        do {
            connection = try await transport.playbackConnection()
        } catch {
            PlaybackLog.connectionFailed(error)
        }
        let target = server.bandwidthProbeTargetKbps
        let maxAge = server.bandwidthProbeMaxAgeSeconds

        if shouldRunAutomaticProbe(server: server, connection: connection, now: now),
           let probeURL = server.bandwidthProbeURL {
            do {
                let outcome = try await transport.probe(
                    probeURL: probeURL, targetKbps: target, manual: false)
                // The result is reported before the start so the server stores
                // it as this device's reading on this connection; the start
                // then carries the fresh reading itself (as the official Apple
                // client does), so the plan is made from a measurement taken
                // just now rather than from whatever the connection last held.
                try? await transport.reportBandwidthProbe(outcome.result)
                return Resolution(connection: connection, estimateKbps: outcome.result.kbps)
            } catch let error as BandwidthProbeError {
                PlaybackLog.probe("quick test unavailable: \(error)")
                if case .rateLimited(let retryAfter) = error {
                    PlaybackLog.probe("automatic tests held for \(retryAfter.map(String.init) ?? "the server's") s")
                }
            } catch {
                PlaybackLog.probe("quick test failed: \(String(describing: error))")
            }
        }
        // No fresh test: send the highest current reading the server holds for
        // this device on this connection — the probe or the playback sample
        // within its lifetime — as the initial estimate. The server computes
        // the same reading from its stored row when the client omits one, so
        // sending it is an explicit statement of the same figure.
        return Resolution(
            connection: connection,
            estimateKbps: currentReading(connection, maxAgeSeconds: maxAge, now: now))
    }

    /// The highest reading the server holds that is still current: the probe
    /// and the playback sample, whichever is faster, judged against the
    /// server's reading lifetime. Nil when neither is current.
    static func currentReading(
        _ connection: PlaybackConnection?,
        maxAgeSeconds: Int?,
        now: Date
    ) -> Int? {
        guard let connection else { return nil }
        var readings: [Int] = []
        if let probe = connection.probe,
           isCurrent(measuredAt: probe.measuredAt, maxAgeSeconds: maxAgeSeconds, now: now) {
            readings.append(probe.kbps)
        }
        if let sample = connection.playbackSample,
           isCurrent(measuredAt: sample.measuredAt, maxAgeSeconds: maxAgeSeconds, now: now) {
            readings.append(sample.kbps)
        }
        return readings.max()
    }

    static func parseISO8601(_ value: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }
}
