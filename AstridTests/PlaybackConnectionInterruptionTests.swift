//
//  PlaybackConnectionInterruptionTests.swift
//  AstridTests
//
//  Playback preservation through a connection interruption: a stream the outage
//  terminated ends restored at the last confirmed position with the viewer's
//  pause state, and is re-acquired after restoration through a fresh attempt
//  at that position — never from the beginning.
//

import AppKit
import Foundation
import Testing

@testable import Astrid

/// A transport that records starts and replays a plan at the requested start
/// position (the server's own `player_start_seconds` carries it).
final class ReacquireTransport: PlaybackTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var starts: [StartRequest] = []
    private(set) var replans: [ReplanRequest] = []
    private(set) var progress: [ProgressSample] = []
    var startError: PlaybackTransportError?
    var replanError: PlaybackTransportError?
    var capabilityFeatures: Set<String> = []
    /// The file a start plays, whatever it asked for.
    var effectiveFileID = 42

    func capabilities() async throws -> PlaybackCapabilities {
        PlaybackCapabilities(installationID: "install-1", revision: nil, state: nil,
                             isAllowed: true, protocolVersions: [3],
                             features: capabilityFeatures, deliveries: [])
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        lock.lock()
        starts.append(request)
        let failure = startError
        lock.unlock()
        if let failure { throw failure }
        // The server plans from the requested start position: the same player
        // clock start as the source position on a direct plan.
        let plan = Self.plan(position: request.startPositionSeconds ?? 0, file: effectiveFileID)
        return .playable(plan)
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        lock.lock()
        replans.append(request)
        let failure = replanError
        lock.unlock()
        if let failure { throw failure }
        return .playable(Self.plan(position: request.positionSeconds ?? 0))
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        lock.lock()
        progress.append(sample)
        lock.unlock()
        return .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        StopReceipt(outcome: "stopped", stopID: request.stopID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws {}
    func fetchSubtitle(artifactURL: String) async throws -> Data { Data() }

    static func plan(position: Double, file: Int = 42) -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan:1", planAttemptKey: "v3:initial", sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: .originalHTTP,
            stream: PlaybackStream(url: "/stream/session-1", protocolName: "http_progressive",
                                   container: "mp4", mimeType: "video/mp4",
                                   headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: position, streamOriginSeconds: 0,
                playerStartSeconds: position, timelineOffsetSeconds: 0,
                canSeekAnywhere: true, seekRestoration: .playerPosition,
                seekWindowStartSeconds: nil, seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: nil, subtitle: nil),
            effectiveRecipe: nil, claims: nil,
            subtitle: SubtitleDecision(mode: .off, trackID: nil, artifact: nil,
                                       embedded: nil, hlsRendition: nil, inventory: []),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [], activeQuality: nil, degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: 42, effectiveMediaFileID: file,
            source: nil, bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }
}

/// An engine that records the loaded plans and seeks, and lets the test send
/// the events (first frame, playing, position) the session reacts to.
@MainActor
final class SessionEngine: PlaybackEngine {
    private(set) var loadedPlans: [PlaybackPlan] = []
    private(set) var seeks: [Double] = []
    private(set) var tolerances: [Double] = []
    private(set) var playing = false
    private var handler: (@Sendable (PlaybackEngineEvent) -> Void)?

    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        loadedPlans.append(plan)
    }

    func seek(toPlayerPosition seconds: Double) async {
        await seek(toPlayerPosition: seconds, tolerance: 0)
    }

    func seek(toPlayerPosition seconds: Double, tolerance: Double) async {
        seeks.append(seconds)
        tolerances.append(tolerance)
    }

    func play() { playing = true }
    func pause() { playing = false }
    func currentPlayerPosition() -> Double { seeks.last ?? 0 }
    func audioTrackOptions() async -> [AudioTrackOption] { [] }
    func selectSubtitle(_ track: SubtitleTrack?) async {}
    func selectAudio(_ track: TrackIdentity?) async {}

    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) {
        self.handler = handler
    }

    func send(_ event: PlaybackEngineEvent) {
        handler?(event)
    }
}

/// A `PlayerSession` with its model, coordinator and scripted engine, for a
/// test to drive.
@MainActor
struct SessionHarness {
    let session: PlayerSession
    let model: PlayerModel
    let coordinator: PlaybackCoordinator
    let engine: SessionEngine
}

@MainActor
struct PlaybackConnectionInterruptionTests {
    private let baseURL = URL(string: "https://silo.example.com")!

    private func makeSession(
        transport: ReacquireTransport,
        engine: SessionEngine
    ) -> SessionHarness {
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model,
            engine: router,
            coordinator: coordinator,
            nowPlaying: PlayerNowPlaying(),
            installationID: "install-1",
            transport: transport,
            capabilities: Self.capabilities,
            playbackContext: Self.context,
            clientFeatures: [],
            serverFeatures: [])
        return SessionHarness(session: session, model: model, coordinator: coordinator, engine: engine)
    }

    static let capabilities = ClientCapabilities(
        videoEvidence: .platformAttested, audioEvidence: .platformAttested,
        codecsVideo: ["h264"], codecsVideoHardware: ["h264"],
        codecsAudio: ["aac"], containers: ["mp4"], maxResolution: nil,
        hdr: false, hdrDetails: nil, videoDecode: [])
    static let context = ClientPlaybackContext(
        formFactor: "desktop", appVersion: "1", appBuild: "1",
        devicePlatform: "macOS", deviceOSVersion: "15.8",
        output: nil, deliveries: [:])

    private static let startRequest = startRequest(resumingAt: nil)
    private static func startRequest(resumingAt position: Double?) -> StartRequest { StartRequest(
        installationID: "install-1",
        fileID: 42, profileID: "p", playbackAttemptID: "attempt-aaaaaaaa",
        clientFeatures: [], qualityPreference: nil, subtitleFidelityPreference: .compatible,
        startPositionSeconds: position, progressPersistence: .server,
        audioTrack: nil, subtitleTrack: nil, metered: nil,
        bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
        capabilities: PlaybackConnectionInterruptionTests.capabilities,
        playbackContext: PlaybackConnectionInterruptionTests.context) }

    /// Starts a session at source 500 (as if playback had progressed to there)
    /// with the viewer watching, so the model and coordinator hold the last
    /// confirmed position and the "wants to play" intent.
    func startWatching(
        at position: Double = 500, transport: ReacquireTransport = ReacquireTransport()
    ) async -> SessionHarness {
        let engine = SessionEngine()
        let harness = makeSession(transport: transport, engine: engine)
        let session = harness.session
        let model = harness.model
        let coordinator = harness.coordinator
        let plan = ReacquireTransport.plan(position: position)
        _ = try? await coordinator.adopt(.playable(plan))
        model.update(plan: plan)
        model.update(positionSeconds: position)
        coordinator.notePlayerPosition(position)
        model.update(wantsToPlay: true)
        model.update(stage: .playing)
        return harness
    }

    @Test
    func pausedTimeoutEndsOnceAndResumesWithFreshProgress() async throws {
        let old = await startWatching(at: 512.75)
        old.model.update(wantsToPlay: false)
        old.model.update(stage: .paused)
        var positions: [Double] = []
        old.session.onPausedTimeout = { [weak session = old.session] position, _ in
            positions.append(position)
            session?.finish()
        }
        await old.session.handleProgressFailure(.sessionPausedTimeout)
        await old.session.leave(reason: .pausedTimeout)
        #expect(positions == [512.75])
        #expect(old.model.notice == nil)
        #expect(old.session.finished)
        #expect(old.coordinator.currentPlan == nil)

        typealias Fixtures = PlaybackStartingTests
        let watch = try WatchState(data: Fixtures.watchDocument(fileIDs: ["42"], position: 99, duration: 7200))
        let client = FakePlaybackClient(watch: watch, capabilities: Fixtures.capabilities)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Fixtures.scope, attemptID: "attempt-resumed",
            capabilitiesProbe: Fixtures.probe, watch: watch, startPosition: positions.first)
        let transport = ReacquireTransport()
        let resumed = makeSession(transport: transport, engine: SessionEngine())
        defer { resumed.session.finish() }
        await resumed.session.begin(request: request.startRequest)
        #expect(transport.starts.count == 1)
        #expect(transport.starts.first?.startPositionSeconds == 512.75)
        #expect(resumed.engine.loadedPlans.count == 1)
        #expect(resumed.model.wantsToPlay)
        await resumed.session.report()
        #expect(transport.progress.first?.isPaused == false)
        #expect(transport.progress.first?.positionSeconds == 512.75)
    }

    @Test
    func missedHeartbeatOnlyStartsRecoveryWhenMediaIsWaiting() async {
        let harness = await startWatching()
        defer { harness.session.finish() }
        let failure = PlaybackTransportError.network(URLError(.networkConnectionLost))
        for stage in [PlayerModel.Stage.playing, .paused] {
            harness.model.update(stage: stage)
            await harness.session.handleProgressFailure(failure)
            #expect(harness.model.stage == stage)
            #expect(!harness.session.reconnecting)
        }
        harness.model.update(stage: .rebuffering)
        await harness.session.handleProgressFailure(failure)
        #expect(harness.model.stage == .reconnecting)
        harness.session.stopReconnectCycle()
    }

    @Test func bufferedDirectPlayStaysCoveredUntilTheClockMoves() async {
        let harness = makeSession(transport: ReacquireTransport(), engine: SessionEngine())
        let (session, model, engine) = (harness.session, harness.model, harness.engine)
        defer { session.finish() }
        await session.begin(request: Self.startRequest)
        engine.send(.ready)
        engine.send(.bufferLevel(aheadSeconds: 200, isEmpty: false))
        engine.send(.playing)
        engine.send(.firstFrame)
        engine.send(.position(0))
        #expect(model.isWaitingForPlayback)
        #expect(!model.isPlaying)
        engine.send(.position(0.25))
        #expect(!model.isWaitingForPlayback)
        #expect(model.isPlaying)
        engine.send(.rebuffering(reason: nil))
        #expect(!model.isWaitingForPlayback)
    }

    // MARK: - The stream the outage terminated

    @Test
    func aLostStreamLeavesThePlayerRestoredAtTheLastPositionAndMarkedForReacquire() async {
        let harness = await startWatching(at: 500)
        let (session, model, coordinator) = (harness.session, harness.model, harness.coordinator)
        defer { session.finish() }

        session.failConnectionLost()

        // The plan and position are preserved; the player is left restored
        // with the failure notice and the manual retry, and the session is
        // marked for re-acquisition once the connection returns.
        #expect(coordinator.currentPlan != nil)
        #expect(model.positionSeconds == 500)
        #expect(model.wantsToPlay)
        #expect(model.canRetry)
        #expect(model.notice == .connectionLost)
        if case .failed(.connectionLost) = model.stage {
            // expected
        } else {
            Issue.record("expected the connection-lost failure stage, got \(model.stage)")
        }
        #expect(session.playbackReacquired)
    }

    @Test
    func aPausedViewerStaysPausedAcrossReestablishment() async {
        let transport = ReacquireTransport()
        let engine = SessionEngine()
        let harness = makeSession(transport: transport, engine: engine)
        let (session, model, coordinator) = (harness.session, harness.model, harness.coordinator)
        defer { session.finish() }
        let plan = ReacquireTransport.plan(position: 300)
        _ = try? await coordinator.adopt(.playable(plan))
        model.update(plan: plan)
        model.update(positionSeconds: 300)
        coordinator.notePlayerPosition(300)
        model.update(wantsToPlay: false)
        model.update(stage: .paused)
        session.originalRequest = Self.startRequest

        session.failConnectionLost()
        #expect(model.wantsToPlay == false, "pausing is the viewer's intent and survives the outage")

        session.reestablishAfterReconnection()
        // Wait for the fresh attempt to reach the transport.
        await waitUntil { !transport.starts.isEmpty }

        // The fresh attempt starts at the preserved position (never 0), and
        // because the viewer was paused it is adopted paused: `model.wantsToPlay`
        // is still false, so the plan's `play()` in the engine is followed by a
        // pause — the session's own intent decides `resume`.
        let request = try? #require(transport.starts.first)
        #expect(request?.startPositionSeconds == 300)
        #expect(model.wantsToPlay == false)
        #expect(session.playbackReacquired == false)
        #expect(coordinator.attemptID == request?.playbackAttemptID)
        #expect(coordinator.attemptID != "attempt-aaaaaaaa", "a fresh attempt mints a new attempt id")
        // The engine was paused after the plan was adopted: a viewer who
        // paused is never resumed into playing by re-acquisition.
        await waitUntil { !harness.engine.playing }
        #expect(!harness.engine.playing, "a paused viewer's re-acquired stream stays paused")
    }

    @Test
    func reestablishmentUsesAFreshAttemptAtTheConfirmedPositionNeverFromTheBeginning() async {
        let transport = ReacquireTransport()
        let harness = await startWatching(at: 500, transport: transport)
        let session = harness.session
        defer { session.finish() }
        session.originalRequest = Self.startRequest

        session.failConnectionLost()
        session.reestablishAfterReconnection()
        await waitUntil { transport.starts.count == 1 }

        let request = try? #require(transport.starts.first)
        // A fresh attempt at the confirmed position: not 0, not nil (which
        // would let the server resolve a stale saved resume point).
        #expect(request?.startPositionSeconds == 500)
        #expect(request?.playbackAttemptID != "attempt-aaaaaaaa")
        #expect(request?.fileID == 42)
        #expect(request?.profileID == "p")
        #expect(transport.starts.count == 1)
    }

    @Test
    func reestablishingWithoutALostStreamDoesNothing() async {
        let transport = ReacquireTransport()
        let harness = await startWatching(at: 500, transport: transport)
        let session = harness.session
        defer { session.finish() }
        session.originalRequest = Self.startRequest
        // `playbackReacquired` is false: a valid stream is never re-acquired.
        #expect(!session.playbackReacquired)
        session.reestablishAfterReconnection()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(transport.starts.isEmpty, "a preserved stream is not restarted")
    }

    @Test
    func theRetryButtonItselfReacquiresAtTheConfirmedPosition() async {
        let transport = ReacquireTransport()
        let harness = await startWatching(at: 420, transport: transport)
        let session = harness.session
        defer { session.finish() }
        session.originalRequest = Self.startRequest

        session.failConnectionLost()
        session.retry()
        await waitUntil { transport.starts.count == 1 }
        #expect(transport.starts.first?.startPositionSeconds == 420)
        #expect(!session.playbackReacquired, "a manual retry consumes the re-acquisition flag")
    }

    @Test
    func retryingAStartThatNeverPlayedKeepsTheOriginalResumePoint() async {
        let transport = ReacquireTransport()
        let session = makeSession(transport: transport, engine: SessionEngine()).session
        defer { session.finish() }
        session.originalRequest = Self.startRequest(resumingAt: 640)
        session.failConnectionLost()
        session.connectionRestored()
        await waitUntil { transport.starts.count == 1 }
        #expect(transport.starts.first?.startPositionSeconds == 640)
    }

    @Test
    func aSecondOutageDuringRecoveryPreservesTheRetryPosition() async {
        let transport = ReacquireTransport()
        let harness = await startWatching(at: 640, transport: transport)
        let session = harness.session
        defer { session.finish() }
        session.originalRequest = Self.startRequest
        session.started = true
        harness.coordinator.beginNewAttempt(attemptID: "retry")
        await session.handleFreshAttemptFailure(
            .network(URLError(.networkConnectionLost)), attemptID: "retry", sourcePosition: 640)
        #expect(session.playbackReacquired)
        #expect(harness.model.canRetry)
        session.connectionRestored()
        await waitUntil { transport.starts.count == 1 }
        #expect(transport.starts.first?.startPositionSeconds == 640)
        #expect(!session.playbackReacquired)
    }

    @Test
    func aRestoredConnectionReacquiresALostStreamAtTheConfirmedPosition() async {
        let transport = ReacquireTransport()
        let harness = await startWatching(at: 640, transport: transport)
        let session = harness.session
        defer { session.finish() }
        session.originalRequest = Self.startRequest

        session.failConnectionLost()
        session.connectionRestored()
        await waitUntil { transport.starts.count == 1 }
        #expect(transport.starts.first?.startPositionSeconds == 640)
        #expect(session.playbackReacquired == false)
    }

    /// A reconnect cycle that is still waiting (the outage ended before its
    /// budget) retries at once when the connection comes back, rather than
    /// sleeping out the next backoff step.
    @Test
    func aRestoredConnectionRetriesAReconnectCycleImmediately() async {
        let transport = ReacquireTransport()
        let engine = SessionEngine()
        let harness = makeSession(transport: transport, engine: engine)
        let (session, model, coordinator) = (harness.session, harness.model, harness.coordinator)
        defer { session.finish() }
        let plan = ReacquireTransport.plan(position: 200)
        // A reconnect replan carries the attempt id the start recorded.
        coordinator.beginNewAttempt(attemptID: Self.startRequest.playbackAttemptID)
        _ = try? await coordinator.adopt(.playable(plan))
        model.update(plan: plan)
        model.update(positionSeconds: 200)
        coordinator.notePlayerPosition(200)
        model.update(wantsToPlay: true)
        model.update(stage: .playing)
        session.originalRequest = Self.startRequest

        // The stream dropped and its reconnect cycle is sleeping before its
        // first attempt.
        session.startReconnectCycle()
        #expect(session.reconnecting)
        #expect(transport.replans.isEmpty)

        session.connectionRestored()
        await waitUntil { !transport.replans.isEmpty }
        #expect(transport.replans.count == 1, "the cycle retried at once, not after the backoff")
        #expect(transport.replans.first?.positionSeconds == 200)
    }

    /// A preserved stream (playing, no reconnect cycle, no lost stream) is
    /// not touched by a restored-connection signal.
    @Test
    func aRestoredConnectionLeavesAPreservedStreamUntouched() async {
        let transport = ReacquireTransport()
        let engine = SessionEngine()
        let harness = makeSession(transport: transport, engine: engine)
        let (session, model, coordinator) = (harness.session, harness.model, harness.coordinator)
        defer { session.finish() }
        let plan = ReacquireTransport.plan(position: 100)
        _ = try? await coordinator.adopt(.playable(plan))
        model.update(plan: plan)
        model.update(stage: .playing)
        model.update(wantsToPlay: true)

        session.connectionRestored()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(transport.starts.isEmpty)
        #expect(transport.replans.isEmpty)
    }
}
