//
//  PlaybackQualitySessionTests.swift
//  AstridTests
//
//  The session's quality preference through starts, fresh attempts and the
//  legacy `original` alias.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackQualitySessionTests {
    /// A pinned preference on the start request reaches the menu; later
    /// selections and Restore stay in step with the session.
    @Test
    func sessionStartCopiesPinnedQualityPreferenceToTheMenu() async {
        let transport = ReacquireTransport()
        let (session, model) = Self.makeSession(transport: transport)
        defer { session.finish() }

        await session.begin(request: Self.startRequest(qualityPreference: "1080p-high"))
        #expect(session.qualityPreference == "1080p-high")
        #expect(model.qualityPreference == "1080p-high")
        #expect(model.selectedQualityTitle == "1080p-high")

        session.select(quality: "720p-medium")
        #expect(model.qualityPreference == "720p-medium")
        await waitUntil { transport.replans.count >= 1 }
        #expect(transport.replans.last?.qualityPreference == "720p-medium")

        session.restoreQuality()
        #expect(model.qualityPreference == "auto")
        await waitUntil { transport.replans.count >= 2 }
        #expect(transport.replans.last?.qualityPreference == "auto")
    }

    /// The legacy `original` preference is Auto in the buffering-quality
    /// handling, matching the menu's normalisation.
    @Test
    func legacyOriginalPreferenceCountsAsAutoForBuffering() async {
        let transport = ReacquireTransport()
        let (session, model) = Self.makeSession(transport: transport)
        defer { session.finish() }

        await session.begin(request: Self.startRequest(qualityPreference: "original"))
        #expect(session.qualityPreference == "original")
        #expect(session.isAutoQuality)
        #expect(model.selectedQualityTitle == "Auto")
    }

    /// A fresh attempt preserves an omitted preference so the profile's saved
    /// quality still applies, but carries an explicit viewer choice.
    @Test
    func freshAttemptPreservesOmittedQualityAndCarriesExplicitChoice() async {
        let transport = ReacquireTransport()
        let (session, model) = Self.makeSession(transport: transport)
        defer { session.finish() }

        await session.begin(request: Self.startRequest(qualityPreference: nil))
        #expect(transport.starts.first?.qualityPreference == nil)

        await session.runFreshAttempt(at: 20)
        #expect(transport.starts.count == 2)
        #expect(transport.starts.last?.qualityPreference == nil)

        session.select(quality: "1080p-high")
        await waitUntil { transport.replans.count >= 1 }
        await session.runFreshAttempt(at: 30)
        #expect(transport.starts.count == 3)
        #expect(transport.starts.last?.qualityPreference == "1080p-high")
        #expect(model.qualityPreference == "1080p-high")
    }

    /// A quality pick made while the fresh start request is in flight is
    /// applied as a `quality_change` once its plan is adopted.
    @Test
    func freshAttemptAppliesQualityChoiceMadeWhileStarting() async {
        let transport = BlockingStartTransport()
        let (session, model) = Self.makeSession(transport: transport)
        defer { session.finish() }
        session.originalRequest = Self.startRequest(qualityPreference: "1080p-high")

        let task = Task { await session.runFreshAttempt(at: 10) }
        await waitUntil { transport.starts.count == 1 }
        session.select(quality: "720p-medium")
        #expect(model.qualityPreference == "720p-medium")

        transport.releaseStart()
        await task.value
        await waitUntil { transport.replans.count >= 1 }
        #expect(transport.replans.last?.operation == .qualityChange)
        #expect(transport.replans.last?.qualityPreference == "720p-medium")
    }

    /// Restoring quality while the fresh start request is in flight also
    /// clears the learned limit on the plan that follows.
    @Test
    func freshAttemptAppliesRestoreMadeWhileStarting() async {
        let transport = BlockingStartTransport()
        let (session, model) = Self.makeSession(transport: transport)
        defer { session.finish() }
        session.originalRequest = Self.startRequest(qualityPreference: "1080p-high")

        let task = Task { await session.runFreshAttempt(at: 10) }
        await waitUntil { transport.starts.count == 1 }
        session.restoreQuality()
        #expect(model.qualityPreference == "auto")

        transport.releaseStart()
        await task.value
        await waitUntil { transport.replans.count >= 1 }
        #expect(transport.replans.last?.operation == .qualityChange)
        #expect(transport.replans.last?.qualityPreference == "auto")
        #expect(transport.replans.last?.learnedLimit == "clear")
    }

    // MARK: - Helpers

    private static func makeSession(
        transport: any PlaybackTransport
    ) -> (session: PlayerSession, model: PlayerModel) {
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(
            transport: transport, engine: router,
            mediaBaseURL: URL(string: "https://silo.example.com")!)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator,
            nowPlaying: PlayerNowPlaying(), installationID: "install-1",
            transport: transport,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context,
            clientFeatures: [], serverFeatures: [])
        return (session, model)
    }

    private static func startRequest(qualityPreference: String?) -> StartRequest {
        StartRequest(
            installationID: "install-1", fileID: 42, profileID: "p",
            playbackAttemptID: "attempt-aaaaaaaa", clientFeatures: [],
            qualityPreference: qualityPreference,
            subtitleFidelityPreference: .compatible,
            startPositionSeconds: nil, progressPersistence: .server,
            audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context)
    }
}

/// A transport whose first start waits until the test releases it, so a
/// quality choice can be made while the fresh start request is in flight.
private final class BlockingStartTransport: PlaybackTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedStarts: [StartRequest] = []
    private var recordedReplans: [ReplanRequest] = []
    private var blocksNextStart = true
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var starts: [StartRequest] { withLock { recordedStarts } }
    var replans: [ReplanRequest] { withLock { recordedReplans } }

    func capabilities() async throws -> PlaybackCapabilities {
        PlaybackCapabilities(
            installationID: "install-1", revision: nil, state: nil,
            isAllowed: true, protocolVersions: [3], features: [], deliveries: [])
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        let shouldBlock = withLock {
            recordedStarts.append(request)
            defer { blocksNextStart = false }
            return blocksNextStart
        }
        if shouldBlock {
            await withCheckedContinuation { continuation in
                let resumeNow = withLock {
                    if released { return true }
                    waiters.append(continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }
        return .playable(ReacquireTransport.plan(position: request.startPositionSeconds ?? 0))
    }

    func releaseStart() {
        let pending = withLock {
            released = true
            let current = waiters
            waiters = []
            return current
        }
        for continuation in pending { continuation.resume() }
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        withLock { recordedReplans.append(request) }
        return .playable(ReacquireTransport.plan(position: request.positionSeconds ?? 0))
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        StopReceipt(outcome: "stopped", stopID: request.stopID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws {}
    func fetchSubtitle(artifactURL: String) async throws -> Data { Data() }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
