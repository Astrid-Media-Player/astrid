//
//  PlaybackDependencyRetryTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackDependencyRetryTests {
    @Test
    func aSiloDependencyFailureCarriesItsRetryDelay() throws {
        let problem = try dependencyProblem()
        let proxyProblem = try dependencyProblem(origin: "https://proxy.example")
        for isStart in [true, false] {
            #expect(PlaybackAPIClient.mapFailure(status: 503, body: problem, isStart: isStart, retryAfter: 7)
                == .dependencyUnavailable(retryAfter: 7))
            #expect(PlaybackAPIClient.mapFailure(status: 503, body: problem, isStart: isStart) == .unavailable)
            #expect(PlaybackAPIClient.mapFailure(status: 503, body: proxyProblem, isStart: isStart, retryAfter: 7)
                == .unavailable)
        }
        #expect(PlaybackAPIClient.mapFailure(status: 500, body: problem, retryAfter: 7) == .unavailable)
        #expect(PlaybackAPIClient.mapFailure(status: 503, body: Data(), retryAfter: 7) == .unavailable)
    }

    @Test(arguments: [
        PlaybackTransportError.dependencyUnavailable(retryAfter: 7),
        .network(URLError(.timedOut))
    ])
    func aStartReplaysTheSameRequestAndLoadsOnce(error: PlaybackTransportError) async throws {
        let plan = ReacquireTransport.plan(position: 37.5)
        let transport = RetryTransport(starts: [
            .failure(error), .success(.playable(plan))
        ])
        let engine = SessionEngine()
        let coordinator = makeCoordinator(transport, engine: engine)
        let request = Self.startRequest

        let decision = try await coordinator.requestStart(request) { await transport.recordDelay($0) }
        try await coordinator.adopt(decision)

        let (requests, delays) = await (transport.starts, transport.delays)
        #expect(requests == [request, request])
        #expect(delays == [error == .dependencyUnavailable(retryAfter: 7) ? .seconds(7) : .milliseconds(500)])
        #expect(coordinator.attemptID == request.playbackAttemptID)
        #expect(coordinator.currentPlan == plan)
        #expect(engine.loadedPlans == [plan])
    }

    /// Silo Web keeps a start going for a minute; a longer server delay is
    /// left to the viewer.
    @Test(arguments: [25, 61])
    func aStartHonoursTheRetryBudget(seconds: Int) async {
        let error = PlaybackTransportError.dependencyUnavailable(retryAfter: seconds)
        let transport = RetryTransport(starts: Array(repeating: .failure(error), count: 4))
        let coordinator = makeCoordinator(transport, engine: SessionEngine())
        let request = Self.startRequest

        await #expect(throws: error) {
            try await coordinator.requestStart(request) { await transport.recordDelay($0) }
        }

        let (requests, delays) = await (transport.starts, transport.delays)
        #expect(requests == Array(repeating: request, count: seconds <= 60 ? 3 : 1))
        #expect(delays == (seconds <= 60 ? [.seconds(25), .seconds(25)] : []))
    }

    @Test
    func anUnreachableServerIsAskedForAMinuteWithGrowingWaits() {
        let error = PlaybackTransportError.unavailable
        var delays: [Duration] = []
        while let delay = error.startRetryDelay(after: delays.count, waited: delays.reduce(.zero, +)) {
            delays.append(delay)
        }
        #expect(delays.prefix(5) == [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(5)])
        #expect(delays.reduce(.zero, +) == .seconds(60))
        #expect(PlaybackTransportError.dependencyUnavailable(retryAfter: 0)
            .startRetryDelay(after: 0, waited: .zero) == .milliseconds(500))
        #expect(PlaybackTransportError.validation(message: "no").startRetryDelay(after: 0, waited: .zero) == nil)
    }

    @Test
    func cancellationDuringTheStartDelayPreventsAnotherPost() async {
        let transport = RetryTransport(starts: [.failure(.dependencyUnavailable(retryAfter: 7))])
        let engine = SessionEngine()
        let coordinator = makeCoordinator(transport, engine: engine)
        let request = Self.startRequest

        let attempt = Task {
            try await coordinator.requestStart(request) { delay in
                #expect(delay == .seconds(7))
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await attempt.value }

        let requests = await transport.starts
        #expect(requests == [request])
        #expect(coordinator.currentPlan == nil)
        #expect(engine.loadedPlans.isEmpty)
    }

    @Test
    func aSupersededStartCannotReclaimTheAttemptAfterWaiting() async {
        let transport = RetryTransport(starts: [.failure(.dependencyUnavailable(retryAfter: 7))])
        let coordinator = makeCoordinator(transport, engine: SessionEngine())
        let request = Self.startRequest
        await #expect(throws: CancellationError.self) {
            try await coordinator.requestStart(request) { _ in
                coordinator.beginNewAttempt(attemptID: "replacement")
            }
        }
        #expect(coordinator.attemptID == "replacement")
        #expect(await transport.starts == [request])
    }

    @Test(arguments: ["session_expired", "route_preparation_failed"])
    func aReplayedTerminalUsesAFreshAttemptForTheNextStart(reason: String) async {
        let terminal = PlaybackTerminal(reason: reason, message: nil, isRetryable: true)
        let plan = ReacquireTransport.plan(position: 37.5)
        let transport = RetryTransport(starts: [
            .failure(.dependencyUnavailable(retryAfter: 0)),
            .success(.unavailable(terminal)),
            .success(.playable(plan))
        ])
        let (session, engine) = makeSession(transport)
        let model = session.model
        let request = Self.startRequest
        defer { session.finish() }

        await session.begin(request: request)
        if reason == "route_preparation_failed" {
            let replayed = await transport.starts
            #expect(replayed == [request, request])
            #expect(model.canRetry)
            #expect(engine.loadedPlans.isEmpty)
            session.retry()
            await session.attemptTask?.value
        }

        let requests = await transport.starts
        #expect(Array(requests.prefix(2)) == [request, request])
        #expect(requests.count == 3)
        #expect(requests.last?.playbackAttemptID != request.playbackAttemptID)
        #expect(requests.last?.fileID == request.fileID)
        #expect(requests.last?.profileID == request.profileID)
        #expect(engine.loadedPlans == [plan])
    }

    @Test
    func exhaustedQualityChangeKeepsThePlayingSession() async {
        let original = ReacquireTransport.plan(position: 0)
        let transport = RetryTransport(
            starts: [.success(.playable(original))],
            replans: Array(repeating: .failure(.dependencyUnavailable(retryAfter: 0)), count: 3))
        let (session, engine) = makeSession(transport)
        defer { session.finish() }
        await session.begin(request: Self.startRequest)
        session.requestReplan(operation: .qualityChange, qualityPreference: "auto")
        await session.replanTask?.value

        let requests = await transport.replans
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0 == requests.first })
        #expect(await transport.starts == [Self.startRequest])
        #expect(session.coordinator.currentPlan == original)
        #expect(!session.reconnecting)
        #expect(engine.loadedPlans == [original])
        #expect(engine.playing)
    }

    @Test
    func aReplanReplaysTheSameRequestWhileTheOriginalStreamKeepsPlaying() async throws {
        let original = ReacquireTransport.plan(position: 0)
        let replacement = ReacquireTransport.plan(position: 37.5)
        let transport = RetryTransport(replans: [
            .failure(.dependencyUnavailable(retryAfter: 4)), .success(.playable(replacement))
        ])
        let engine = SessionEngine()
        let coordinator = makeCoordinator(transport, engine: engine)
        try await coordinator.adopt(.playable(original))
        let request = Self.replanRequest

        let decision = try await transport.replanWithRetry(request) { delay in
            await MainActor.run {
                #expect(coordinator.currentPlan == original)
                #expect(engine.loadedPlans == [original])
                #expect(engine.playing)
            }
            await transport.recordDelay(delay)
        }

        let (requests, delays) = await (transport.replans, transport.delays)
        #expect(requests == [request, request])
        #expect(delays == [.seconds(4)])
        #expect(decision == .playable(replacement))
    }

    @Test(arguments: [PlaybackTransportError.unavailable, .conflict, .sessionGone, .sessionEnded])
    func anUnrelatedReplanFailureReturnsWithoutAReplay(error: PlaybackTransportError) async {
        let transport = RetryTransport(replans: [.failure(error)])
        let request = Self.replanRequest

        await #expect(throws: error) {
            try await transport.replanWithRetry(request) { await transport.recordDelay($0) }
        }

        let (requests, delays) = await (transport.replans, transport.delays)
        #expect(requests == [request])
        #expect(delays.isEmpty)
    }

    @Test(arguments: [4, 61])
    func aReplanHonoursTheRetryBudget(seconds: Int) async {
        let error = PlaybackTransportError.dependencyUnavailable(retryAfter: seconds)
        let transport = RetryTransport(replans: Array(repeating: .failure(error), count: 3))
        let request = Self.replanRequest

        await #expect(throws: error) {
            try await transport.replanWithRetry(request) { await transport.recordDelay($0) }
        }

        let (requests, delays) = await (transport.replans, transport.delays)
        #expect(requests == Array(repeating: request, count: seconds <= 60 ? 3 : 1))
        #expect(delays == (seconds <= 60 ? [.seconds(4), .seconds(4)] : []))
    }

    @Test
    func cancellationDuringTheReplanDelayPreventsAnotherPost() async {
        let transport = RetryTransport(replans: [.failure(.dependencyUnavailable(retryAfter: 4))])
        let request = Self.replanRequest

        let replan = Task {
            try await transport.replanWithRetry(request) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await replan.value }

        let requests = await transport.replans
        #expect(requests == [request])
    }

    private func dependencyProblem(origin: String = "https://siloserver.org") throws -> Data {
        try JSONEncoder().encode(SiloProblem(
            type: "\(origin)/docs/api/v2/problems/dependency_unavailable", title: "Service Unavailable",
            status: 503, detail: "Playback storage is temporarily unavailable.", instance: "/api/v2/playback/start"))
    }

    private func makeSession(_ transport: RetryTransport) -> (PlayerSession, SessionEngine) {
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = makeCoordinator(transport, engine: router)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let request = Self.startRequest
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: request.installationID, transport: transport, capabilities: request.capabilities,
            playbackContext: request.playbackContext, clientFeatures: request.clientFeatures, serverFeatures: [])
        return (session, engine)
    }

    private func makeCoordinator(_ transport: RetryTransport, engine: any PlaybackEngine) -> PlaybackCoordinator {
        PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: PlaybackCoordinatorTests.baseURL)
    }

    private static let startRequest = StartRequest(
        installationID: "install-1", fileID: 42, profileID: "profile-1", playbackAttemptID: "attempt-golden-0001",
        clientFeatures: ["playback_plan_v3"], qualityPreference: "original", subtitleFidelityPreference: .compatible,
        startPositionSeconds: 12.5, progressPersistence: .client,
        audioTrack: TrackSelection(id: "file:42:audio:1", index: 1), subtitleTrack: nil,
        metered: false, bandwidthEstimateKbps: 8_000, bandwidthEstimateSource: .probe,
        capabilities: PlaybackConnectionInterruptionTests.capabilities, playbackContext: PlaybackConnectionInterruptionTests.context)

    private static let replanRequest = ReplanRequest(
        installationID: "install-1", sessionID: "session-1", operation: .qualityChange,
        playbackAttemptID: "attempt-golden-0001", replanRequestID: "replan-golden-0001",
        failedPlanID: "plan:1", planAttemptID: "plan-attempt-1", planAttemptKey: "v3:initial",
        attemptedPlanKeys: [], attemptCount: 1, qualityPreference: "original", positionSeconds: 37.5,
        clientFeatures: ["playback_plan_v3"], failure: nil, selectedTracks: nil,
        capabilities: PlaybackConnectionInterruptionTests.capabilities, playbackContext: PlaybackConnectionInterruptionTests.context)
}

private actor RetryTransport: PlaybackTransport {
    private let startResponses: [Result<PlaybackDecision, PlaybackTransportError>]
    private let replanResponses: [Result<PlaybackDecision, PlaybackTransportError>]
    private(set) var starts: [StartRequest] = []
    private(set) var replans: [ReplanRequest] = []
    private(set) var delays: [Duration] = []

    init(
        starts: [Result<PlaybackDecision, PlaybackTransportError>] = [],
        replans: [Result<PlaybackDecision, PlaybackTransportError>] = []
    ) {
        startResponses = starts
        replanResponses = replans
    }

    func recordDelay(_ delay: Duration) {
        delays.append(delay)
    }

    func capabilities() async throws -> PlaybackCapabilities {
        PlaybackCapabilities(installationID: "install-1", revision: nil, state: nil,
                             isAllowed: true, protocolVersions: [3], features: ["playback_plan_v3"], deliveries: [])
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        let index = starts.count
        starts.append(request)
        guard startResponses.indices.contains(index) else {
            Issue.record("Unexpected playback start")
            throw PlaybackTransportError.conflict
        }
        return try startResponses[index].get()
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        let index = replans.count
        replans.append(request)
        guard replanResponses.indices.contains(index) else {
            Issue.record("Unexpected playback replan")
            throw PlaybackTransportError.conflict
        }
        return try replanResponses[index].get()
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt { .applied }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        StopReceipt(outcome: "stopped", stopID: request.stopID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws {}

    func fetchSubtitle(artifactURL: String) async throws -> Data { Data() }
}
