//
//  PlayerPolishSessionTests.swift
//  AstridTests
//
//  The player polish pass's session-level rules: the seek tick filter and the
//  connection probe reading. No player, window or server is started.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Seek tick filter

struct SeekTickFilterTests {
    @Test
    func ticksCloserToTheSeekOriginThanToTheTargetAreStale() {
        // Seek from 60 s to 120 s.
        #expect(PlayerSession.isStaleSeekTick(61.0, origin: 60, target: 120))
        #expect(PlayerSession.isStaleSeekTick(89.9, origin: 60, target: 120))
        // The midpoint is the landing point: ticks from there on count.
        #expect(!PlayerSession.isStaleSeekTick(90.1, origin: 60, target: 120))
        #expect(!PlayerSession.isStaleSeekTick(120.0, origin: 60, target: 120))
        // A backward seek (120 s to 30 s).
        #expect(PlayerSession.isStaleSeekTick(119.0, origin: 120, target: 30))
        #expect(PlayerSession.isStaleSeekTick(76.0, origin: 120, target: 30))
        #expect(!PlayerSession.isStaleSeekTick(74.0, origin: 120, target: 30))
    }

    @Test
    func backToBackSeeksMeasureFromThePriorOptimisticTarget() {
        // A second seek during the first one (60 → 120, then 120 → 20).
        // Ticks at the old origin (60) are closer to 20? No: |60-120| = 60
        // vs |60-20| = 40, so they pass once they are nearer the latest
        // target than the prior optimistic position, as the official player
        // allows.
        #expect(PlayerSession.isStaleSeekTick(80, origin: 120, target: 20))
        #expect(!PlayerSession.isStaleSeekTick(60, origin: 120, target: 20))
    }
}

// MARK: - Connection probe reading

struct ConnectionProbeReadingTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func stamp(secondsAgo: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: now.addingTimeInterval(-secondsAgo))
    }

    @Test
    func aSettledReadingProvesTheLinkEvenBelowTheTarget() {
        #expect(PlaybackConnectionProbe.provesLink(kbps: 6_750, lowerBound: false, targetKbps: 13_500))
        #expect(PlaybackConnectionProbe.provesLink(kbps: 4_000, lowerBound: true, targetKbps: 13_500) == false)
        #expect(PlaybackConnectionProbe.provesLink(kbps: 13_500, lowerBound: true, targetKbps: 13_500))
    }

    @Test
    func aSettledReadingMeansNoNewProbeIsDueUnlessRetestAfterHasPassed() {
        let server = PlaybackCapabilities(
            installationID: "i", revision: nil, state: "available", isAllowed: true,
            protocolVersions: [3],
            features: [
                PlaybackCapabilities.Feature.playbackPlanV3.rawValue,
                PlaybackCapabilities.Feature.bufferingQuality.rawValue,
                PlaybackCapabilities.Feature.connectionSpeed.rawValue
            ],
            deliveries: [],
            bandwidthProbeURL: "http://10.10.0.2:8090/api/v2/playback/bandwidth-probe?media_path=true",
            bandwidthProbeTargetKbps: 13_500,
            bandwidthProbeAutomatic: true,
            bandwidthProbeMaxAgeSeconds: 86_400)
        let settled = PlaybackConnection(
            connection: "local",
            probe: PlaybackProbeReading(kbps: 6_750, lowerBound: false,
                                        measuredAt: Self.stamp(secondsAgo: 60), transport: "wifi"),
            playbackSample: nil, learnedLimit: nil, autoBudgetKbps: nil, retestAfter: nil)
        // A settled reading measured the link as it is: it proves the link
        // even below the target, so no automatic probe runs on every start.
        #expect(!PlaybackConnectionProbe.shouldRunAutomaticProbe(
            server: server, connection: settled, now: Self.now))
        // Until the server's retest_after for a first-strike learned limit:
        // before the deadline it waits, once reached the link is due for a
        // fresh quick probe even though the old settled reading still exists.
        let waiting = PlaybackConnection(
            connection: "local", probe: settled.probe, playbackSample: nil,
            learnedLimit: nil, autoBudgetKbps: nil,
            retestAfter: Self.stamp(secondsAgo: -600))
        #expect(!PlaybackConnectionProbe.shouldRunAutomaticProbe(
            server: server, connection: waiting, now: Self.now))
        let due = PlaybackConnection(
            connection: "local", probe: settled.probe, playbackSample: nil,
            learnedLimit: nil, autoBudgetKbps: nil,
            retestAfter: Self.stamp(secondsAgo: 60))
        #expect(PlaybackConnectionProbe.shouldRunAutomaticProbe(
            server: server, connection: due, now: Self.now))
    }

    @Test
    func theCurrentReadingIsTheHighestOfProbeAndSampleWithinTheirLifetime() {
        let connection = PlaybackConnection(
            connection: "local",
            probe: PlaybackProbeReading(kbps: 6_750, lowerBound: false,
                                        measuredAt: Self.stamp(secondsAgo: 60), transport: "wifi"),
            playbackSample: PlaybackSampleReading(kbps: 95_000, measuredAt: Self.stamp(secondsAgo: 30)),
            learnedLimit: nil, autoBudgetKbps: nil, retestAfter: nil)
        #expect(PlaybackConnectionProbe.currentReading(
            connection, maxAgeSeconds: 86_400, now: Self.now) == 95_000)
        // Beyond the lifetime neither counts.
        #expect(PlaybackConnectionProbe.currentReading(
            connection, maxAgeSeconds: 10, now: Self.now) == nil)
    }
}
