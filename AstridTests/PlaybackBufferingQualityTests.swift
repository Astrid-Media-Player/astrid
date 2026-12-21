//
//  PlaybackBufferingQualityTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackConnectionDecodingTests {
    @Test
    func decodesTheConnectionState() throws {
        let json: [String: Any] = [
            "connection": "local",
            "learned_limit": [
                "kbps": 1400,
                "observed_at": "2026-10-17T10:00:00Z",
                "expires_at": "2026-10-18T10:00:00Z"
            ],
            "probe": [
                "kbps": 52000,
                "lower_bound": true,
                "measured_at": "2026-10-17T09:55:00Z",
                "transport": "wifi"
            ],
            "playback_sample": [
                "kbps": 4300,
                "measured_at": "2026-10-17T09:50:00Z"
            ],
            "auto_budget_kbps": 1120,
            "retest_after": "2026-10-17T12:00:00Z"
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let connection = try PlaybackConnectionDecoder.decode(data)
        #expect(connection.connection == "local")
        #expect(connection.isLocal)
        #expect(connection.learnedLimit == PlaybackLearnedLimit(
            kbps: 1400,
            observedAt: "2026-10-17T10:00:00Z",
            expiresAt: "2026-10-18T10:00:00Z"))
        #expect(connection.probe == PlaybackProbeReading(
            kbps: 52000, lowerBound: true,
            measuredAt: "2026-10-17T09:55:00Z", transport: "wifi"))
        #expect(connection.playbackSample?.kbps == 4300)
        #expect(connection.autoBudgetKbps == 1120)
        #expect(connection.retestAfter == "2026-10-17T12:00:00Z")
    }

    @Test
    func aConnectionWithNothingLearnedDecodesToNils() throws {
        let data = try JSONSerialization.data(withJSONObject: ["connection": "remote"])
        let connection = try PlaybackConnectionDecoder.decode(data)
        #expect(connection.learnedLimit == nil)
        #expect(connection.probe == nil)
        #expect(connection.playbackSample == nil)
        #expect(connection.autoBudgetKbps == nil)
        #expect(connection.retestAfter == nil)
    }
}

struct BandwidthProbeMeasurementTests {
    @Test
    func settledRateIgnoresWindowZeroAndUsesTheLastCompleteWindows() {
        let windows: [BandwidthProbeMeasurement.Window] = [
            .init(index: 0, bytes: 1_000_000),
            .init(index: 1, bytes: 2_000_000),
            .init(index: 2, bytes: 3_000_000),
            .init(index: 3, bytes: 4_000_000)
        ]
        // Last two complete windows after window 0: 3 MB + 4 MB over 1000 ms.
        let rate = BandwidthProbeMeasurement.settledRate(windows: windows, windowCount: 2, seconds: 2.0)
        #expect(rate == (7_000_000 * 8) / 1000)
    }

    @Test
    func anIncompleteWindowDoesNotCount() {
        let windows: [BandwidthProbeMeasurement.Window] = [
            .init(index: 0, bytes: 1_000_000),
            .init(index: 1, bytes: 2_000_000),
            .init(index: 2, bytes: 3_000_000)
        ]
        // Only 1.4 s elapsed: window 2 (1.5 s) is not complete yet.
        #expect(BandwidthProbeMeasurement.settledRate(windows: windows, windowCount: 2, seconds: 1.4) == nil)
    }
}

struct PlaybackConnectionProbeTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func stamp(secondsAgo: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: now.addingTimeInterval(-secondsAgo))
    }

    private func connection(probe: PlaybackProbeReading?, retestAfter: String? = nil) -> PlaybackConnection {
        PlaybackConnection(
            connection: "local", probe: probe, playbackSample: nil,
            learnedLimit: nil, autoBudgetKbps: nil, retestAfter: retestAfter)
    }

    private func server(
        automatic: Bool = true, target: Int? = 8000, maxAge: Int? = 86_400
    ) -> PlaybackCapabilities {
        PlaybackCapabilities(
            installationID: "i", revision: nil, state: "available", isAllowed: true,
            protocolVersions: [3],
            features: [
                PlaybackCapabilities.Feature.playbackPlanV3.rawValue,
                PlaybackCapabilities.Feature.bufferingQuality.rawValue,
                PlaybackCapabilities.Feature.connectionSpeed.rawValue
            ],
            deliveries: [],
            bandwidthProbeURL: "http://10.10.0.2:8090/api/v2/playback/bandwidth-probe?media_path=true",
            bandwidthProbeTargetKbps: target,
            bandwidthProbeAutomatic: automatic,
            bandwidthProbeMaxAgeSeconds: maxAge)
    }

    @Test
    func aCurrentSettledReadingProvesTheLink() {
        let probe = PlaybackProbeReading(
            kbps: 9000, lowerBound: false, measuredAt: Self.stamp(secondsAgo: 3600), transport: "wifi")
        #expect(PlaybackConnectionProbe.connectionProvesLink(
            connection(probe: probe), maxAgeSeconds: 86_400, targetKbps: 8000, now: Self.now))
    }

    @Test
    func aLowerBoundReadingOnlyProvesTheLinkWhenItReachesTheTarget() {
        let below = PlaybackProbeReading(
            kbps: 4000, lowerBound: true, measuredAt: Self.stamp(secondsAgo: 60), transport: "wifi")
        let atTarget = PlaybackProbeReading(
            kbps: 8000, lowerBound: true, measuredAt: Self.stamp(secondsAgo: 60), transport: "wifi")
        #expect(!PlaybackConnectionProbe.connectionProvesLink(
            connection(probe: below), maxAgeSeconds: 86_400, targetKbps: 8000, now: Self.now))
        #expect(PlaybackConnectionProbe.connectionProvesLink(
            connection(probe: atTarget), maxAgeSeconds: 86_400, targetKbps: 8000, now: Self.now))
    }

    @Test
    func aStaleReadingDoesNotProveTheLink() {
        let stale = PlaybackProbeReading(
            kbps: 90_000, lowerBound: false,
            measuredAt: Self.stamp(secondsAgo: 100_000), transport: "wifi")
        #expect(!PlaybackConnectionProbe.connectionProvesLink(
            connection(probe: stale), maxAgeSeconds: 86_400, targetKbps: 8000, now: Self.now))
    }

    @Test
    func aQuickTestIsDueWithoutACurrentReading() {
        #expect(PlaybackConnectionProbe.shouldRunAutomaticProbe(
            server: server(), connection: connection(probe: nil), now: Self.now))
    }

    @Test
    func aQuickTestIsNotDueWhenAutomaticTestsAreOff() {
        #expect(!PlaybackConnectionProbe.shouldRunAutomaticProbe(
            server: server(automatic: false), connection: connection(probe: nil), now: Self.now))
    }

    @Test
    func aQuickTestWaitsUntilRetestAfter() {
        let future = Self.stamp(secondsAgo: -3600)
        #expect(!PlaybackConnectionProbe.shouldRunAutomaticProbe(
            server: server(), connection: connection(probe: nil, retestAfter: future), now: Self.now))
        let past = Self.stamp(secondsAgo: 3600)
        #expect(PlaybackConnectionProbe.shouldRunAutomaticProbe(
            server: server(), connection: connection(probe: nil, retestAfter: past), now: Self.now))
    }
}

struct BufferingReplanEncodingTests {
    private static let capabilities = PlaybackRequestEncodingTests.capabilities
    private static let context = PlaybackRequestEncodingTests.context

    private func replan(
        estimate: Int? = nil,
        source: BandwidthEstimateSource? = nil,
        observed: Int? = nil,
        learnedLimit: String? = nil
    ) -> [String: Any] {
        let request = ReplanRequest(
            installationID: "install-1", sessionID: "session",
            operation: .qualityChange,
            playbackAttemptID: "attempt-abcdefgh",
            replanRequestID: "replan-abcdefgh",
            failedPlanID: "plan:abc", planAttemptID: "plan-attempt-1",
            planAttemptKey: "v3:f0144c47fa349e3e",
            attemptedPlanKeys: [], attemptCount: 1,
            qualityPreference: "auto", positionSeconds: 10,
            clientFeatures: ["buffering_quality_v1"], failure: nil,
            selectedTracks: nil,
            capabilities: Self.capabilities, playbackContext: Self.context,
            bandwidthEstimateKbps: estimate, bandwidthEstimateSource: source,
            observedThroughputKbps: observed, learnedLimit: learnedLimit)
        return request.encoded()
    }

    @Test
    func anEstimateWithoutSourceCarriesNoObservedThroughput() {
        let body = replan(estimate: 5600)
        #expect(body["bandwidth_estimate_kbps"] as? Int == 5600)
        #expect(body["bandwidth_estimate_source"] == nil)
        #expect(body["observed_throughput_kbps"] == nil)
        #expect(body["learned_limit"] == nil)
    }

    @Test
    func observedRebufferCarriesTheMeasuredThroughput() {
        let body = replan(estimate: 5600, source: .observedRebuffer, observed: 2500)
        #expect(body["bandwidth_estimate_source"] as? String == "observed_rebuffer")
        #expect(body["observed_throughput_kbps"] as? Int == 2500)
    }

    @Test
    func restoreSendsLearnedLimitClear() {
        let body = replan(learnedLimit: "clear")
        #expect(body["learned_limit"] as? String == "clear")
        #expect(body["bandwidth_estimate_kbps"] == nil)
        #expect(body["bandwidth_estimate_source"] == nil)
    }
}
