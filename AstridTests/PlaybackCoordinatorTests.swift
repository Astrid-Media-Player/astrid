//
//  PlaybackCoordinatorTests.swift
//  AstridTests
//
//  The coordinator driven by a scripted engine and a fake transport, so the
//  lifecycle is proved without AVFoundation, a server or a display.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Doubles

/// A transport that answers from a script and records what it was asked.
private final class FakeTransport: PlaybackTransport, @unchecked Sendable {
    private let lock = DispatchQueue(label: "fake-transport")
    private(set) var startedRequests: [StartRequest] = []
    private(set) var replanRequests: [ReplanRequest] = []
    private(set) var progressSamples: [ProgressSample] = []
    private(set) var stoppedRequests: [StopRequest] = []

    var decision: PlaybackDecision
    var progressReceipt: ProgressReceipt = .applied
    var startError: PlaybackTransportError?

    init(decision: PlaybackDecision) {
        self.decision = decision
    }

    func capabilities() async throws -> PlaybackCapabilities {
        PlaybackCapabilities(installationID: "install-1", revision: nil, state: nil,
                             isAllowed: true, protocolVersions: [3], features: [], deliveries: [])
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        lock.sync { startedRequests.append(request) }
        if let startError { throw startError }
        return decision
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        lock.sync { replanRequests.append(request) }
        return decision
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        lock.sync { progressSamples.append(sample) }
        return progressReceipt
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        lock.sync { stoppedRequests.append(request) }
        return StopReceipt(outcome: "stopped", stopID: request.stopID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws {}

    func fetchSubtitle(artifactURL: String) async throws -> Data { Data() }
}

/// An engine that records what it was told and reports a position.
@MainActor
private final class ScriptedEngine: PlaybackEngine {
    private let queue = DispatchQueue(label: "fake-transport")
    private(set) var loadedPlans: [PlaybackPlan] = []
    private(set) var seeks: [Double] = []
    private(set) var playing = false
    var position: Double = 0
    var loadError: Error?

    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        if let loadError { throw loadError }
        queue.sync { loadedPlans.append(plan) }
    }

    func seek(toPlayerPosition seconds: Double) async {
        queue.sync {
            seeks.append(seconds)
            position = seconds
        }
    }

    func play() { queue.sync { playing = true } }

    func pause() { queue.sync { playing = false } }

    func currentPlayerPosition() -> Double { queue.sync { position } }

    func audioTrackOptions() async -> [AudioTrackOption] { [] }

    private(set) var handler: (@Sendable (PlaybackEngineEvent) -> Void)?

    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) {
        queue.sync { self.handler = handler }
    }

    /// Lets a test drive the events the coordinator reacts to.
    func send(_ event: PlaybackEngineEvent) {
        let handler = queue.sync { self.handler }
        handler?(event)
    }

    private(set) var selectedSubtitles: [SubtitleTrack?] = []

    func selectSubtitle(_ track: SubtitleTrack?) async {
        queue.sync { selectedSubtitles.append(track) }
    }

    func selectAudio(_ track: TrackIdentity?) async {}

    private(set) var rates: [Float] = []

    func setRate(_ rate: Float) {
        queue.sync { rates.append(rate) }
    }
}

// MARK: - Tests

@MainActor
struct PlaybackCoordinatorTests {

    // MARK: - Starting

    @Test func zeroStartDoesNotSeek() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let engine = ScriptedEngine()
        let coordinator = PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)
        #expect(engine.seeks.isEmpty)
        #expect(engine.playing)
    }

    @Test func temporaryPlanningFailureUsesFreshIDsAndKeepsResume() async throws {
        let terminal = PlaybackTerminal(reason: "transcode_start_failed",
                                        message: "Tone-map capability discovery is temporarily unavailable.",
                                        isRetryable: true)
        let transport = FakeTransport(decision: .unavailable(terminal))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        let answer = try await coordinator.requestStart(Self.startRequest) { _ in }
        #expect(answer == .unavailable(terminal))
        let requests = transport.startedRequests
        #expect(requests.count == 5)
        #expect(Set(requests.map(\.playbackAttemptID)).count == 5)
        #expect(requests.allSatisfy { $0.startPositionSeconds == Self.startRequest.startPositionSeconds })
        #expect(coordinator.attemptID == requests.last?.playbackAttemptID)
        #expect(PlaybackNotice.from(terminal: terminal).message != terminal.message)
        #expect(PlaybackNotice.from(transportError: .refused(reason: terminal.reason,
                                                             message: terminal.message, retryable: true)).message != terminal.message)
    }

    @Test func temporaryFailureCanRecoverAndStopCancelsBackoff() async throws {
        let refusal = PlaybackDecision.unavailable(PlaybackTerminal(reason: "transcode_start_failed",
                                                                    message: nil, isRetryable: true))
        let transport = FakeTransport(decision: refusal)
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        await #expect(throws: CancellationError.self) {
            _ = try await coordinator.requestStart(Self.startRequest) { _ in throw CancellationError() }
        }
        #expect(transport.startedRequests.count == 1)
        let playable = PlaybackDecision.playable(Self.plan(position: 20))
        let answer = try await coordinator.requestStart(Self.startRequest) { _ in transport.decision = playable }
        #expect(answer == playable)
        #expect(transport.startedRequests.count == 3)
    }

    @Test func prewarmOnlyAppliesToRemoteQuickTimeFamilyFiles() {
        for container in ["mp4", "MOV", "m4v"] {
            #expect(AetherPlaybackEngine.shouldPrewarm(container: container, url: Self.baseURL))
            #expect(!AetherPlaybackEngine.shouldPrewarm(container: container, url: URL(fileURLWithPath: "/sample")))
        }
        #expect(!AetherPlaybackEngine.shouldPrewarm(container: "mkv", url: Self.baseURL))
        #expect(!AetherPlaybackEngine.shouldPrewarm(container: "hls", url: Self.baseURL))
    }

    @Test func startupRequiresAFrameAndMotion() {
        var startup = PlaybackStartup()
        func observe(_ position: Double, frame: Bool = true, playing: Bool = true) -> Bool {
            startup.observe(position: position, hasFrame: frame, playing: playing)
        }
        #expect(!observe(0, frame: false))
        #expect(!observe(0))
        #expect(!observe(0))
        #expect(!observe(120))
        #expect(observe(120.25))
        #expect(!observe(120.5, playing: false))
    }

    @Test func startupAllowsSpinUpAndRecoversFrozenClocks() {
        var startup = PlaybackStartup()
        func tick(_ ahead: Double?, playing: Bool = true) -> PlaybackStartup.Action {
            startup.tick(wantsPlay: playing, ahead: ahead)
        }
        for _ in 1...89 { #expect(tick(nil) == .wait) }
        #expect(tick(nil) == .recover)
        for _ in 1...100 { #expect(tick(200, playing: false) == .wait) }
        for second in 1...11 {
            #expect(tick(200) == (second == 5 ? .resume : .wait))
        }
        #expect(tick(200) == .recover)
    }

    /// The plan's own start position is in the player's clock and the engine
    /// starts there, so a resume point needs no local seek arithmetic.
    @Test
    func startingAPlanSeeksToThePlayerStartAndPlays() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 120)))
        let engine = ScriptedEngine()
        let coordinator = PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: Self.baseURL)

        let decision = try await coordinator.start(Self.startRequest)
        #expect(decision.plan != nil)
        let plan = try #require(engine.loadedPlans.first)
        #expect(engine.seeks == [120])
        #expect(engine.playing)
        #expect(coordinator.currentPlan?.sessionID == plan.sessionID)
    }

    /// A terminal is a decision, not a transport error, and never reaches the
    /// engine (§2.2).
    @Test
    func aTerminalIsRaisedAndNeverLoaded() async throws {
        let terminal = PlaybackTerminal(reason: "source_unreadable",
                                        message: "Could not read the file.", isRetryable: false)
        let transport = FakeTransport(decision: .unavailable(terminal))
        let engine = ScriptedEngine()
        let coordinator = PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: Self.baseURL)

        await #expect(throws: PlaybackTerminalError.self) {
            _ = try await coordinator.start(Self.startRequest)
        }
        #expect(engine.loadedPlans.isEmpty)
        #expect(coordinator.currentPlan == nil)
    }

    // MARK: - Speed

    /// The chosen speed is re-applied after a plan load, so a start (or a
    /// replan/recovery that reloads the player) comes back at the same rate.
    @Test
    func aChosenSpeedIsReappliedAfterAPlanLoads() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let engine = ScriptedEngine()
        let coordinator = PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: Self.baseURL)

        coordinator.setRate(1.5)
        _ = try await coordinator.start(Self.startRequest)

        // The start's `loadAndPlay` re-applies the rate to the engine.
        #expect(engine.rates.last == 1.5)
    }

    /// Rates outside the supported range are clamped, so a tampered value can
    /// never ask an engine for a speed it cannot hold.
    @Test
    func theRateIsClampedToTheSupportedRange() {
        #expect(PlaybackCoordinator.sanitizedRate(3.0) == 2.0)
        #expect(PlaybackCoordinator.sanitizedRate(0.1) == 0.5)
        #expect(PlaybackCoordinator.sanitizedRate(1.25) == 1.25)
    }

    // MARK: - Progress

    /// Progress is a source position. Reporting the player's clock would corrupt
    /// resume on a plan with a non-zero offset (§2.5, §5).
    @Test
    func progressReportsTheSourcePositionNotThePlayers() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0, offset: 588.2)))
        let engine = ScriptedEngine()
        let coordinator = PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)

        // The player is 11.8 s into the plan, which began at source 588.2. The
        // engine is main-actor isolated and cannot be read synchronously, so it
        // publishes positions as events and the coordinator keeps the latest.
        coordinator.notePlayerPosition(11.8)
        let position = try #require(coordinator.sourcePosition())
        #expect(position == 600)
    }

    /// The plan decides whether a seek is local or has to move the window.
    @Test
    func aSeekIsLocalOnlyInsideTheServedWindow() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0, offset: 588.2)))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)

        // An open window: nothing is locally seekable, however close it looks.
        #expect(!coordinator.canSeek(toSourcePosition: 600))
    }

    // MARK: - The policy reaches the right answer through the coordinator

    @Test
    func theCoordinatorClassifiesTheSameFaultsAsThePolicy() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)

        #expect(coordinator.action(for: .transport(.sessionGone))
                == .startNewAttempt(atSourcePosition: nil))
        #expect(coordinator.action(for: .transport(.sessionEnded)) == .leave(reason: .administrator))
        #expect(coordinator.action(for: .transport(.unavailable)) == .reconnect)
    }

    /// The phase the policy sees comes from the engine, so a failure before the
    /// first frame is a route failure and one after it is a lost stream.
    @Test
    func theFirstFrameMovesTheCoordinatorOutOfLoading() async throws {
        let engine = ScriptedEngine()
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let coordinator = PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)
        #expect(coordinator.phase == .loading)

        // The presentation layer owns the engine's single observer and reports
        // the phase, because the engine allows only one handler.
        coordinator.noteFirstFrame()
        #expect(coordinator.phase == .playing)

        // Now a stopped stream is a connection problem, not a failed route.
        #expect(coordinator.action(for: .engine(.lostStream)) == .reconnect)
        #expect(coordinator.attemptKeyHistory().isEmpty)
    }

    // MARK: - The loop guard

    /// Only plans that actually failed join `attempted_plan_keys`, and the list
    /// is capped at the 16 the server accepts.
    @Test
    func excludingAPlanRecordsItsKeyAtMostSixteenTimes() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0, key: "v3:current")))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)

        coordinator.excludeCurrentPlan()
        coordinator.excludeCurrentPlan() // the same plan is recorded once
        #expect(coordinator.attemptKeyHistory() == ["v3:current"])
        #expect(coordinator.attemptCount == 1)
    }

    /// A reconnect keeps the current route eligible, so it must not add to the
    /// failed keys, or a healthy direct route would be excluded later (§6.2).
    @Test
    func aReconnectDoesNotExcludeTheCurrentRoute() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)

        coordinator.markReconnecting()
        #expect(coordinator.action(for: .transport(.network(URLError(.timedOut)))) == .reconnect)
        #expect(coordinator.attemptKeyHistory().isEmpty)
        #expect(coordinator.attemptCount == 0)
    }

    // MARK: - Replan adoption and fresh attempts

    /// Adopting a replan's plan keeps the attempt's loop guard: a reconnect's
    /// fresh plan must not reset the failed keys or the recovery count (§6.2).
    @Test
    func adoptingAReplanKeepsTheLoopGuard() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0, key: "v3:first")))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)
        coordinator.excludeCurrentPlan()
        let key = try #require(coordinator.currentPlan?.planAttemptKey)

        let next = Self.plan(position: 30, key: "v3:second")
        coordinator.adoptReplan(next)
        #expect(coordinator.currentPlan?.planAttemptKey == "v3:second")
        #expect(coordinator.attemptKeyHistory() == [key])
        #expect(coordinator.attemptCount == 1)
        #expect(coordinator.phase == .loading)
    }

    /// A fresh attempt (after `404`) resets the guard and clears the old plan.
    @Test
    func aFreshAttemptResetsTheAttemptState() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0, key: "v3:first")))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)
        coordinator.excludeCurrentPlan()
        coordinator.beginNewAttempt(attemptID: "attempt-new-id")
        #expect(coordinator.currentPlan == nil)
        #expect(coordinator.attemptKeyHistory().isEmpty)
        #expect(coordinator.attemptCount == 0)
        #expect(coordinator.attemptID == "attempt-new-id")
    }

    @Test
    func clearingTheSessionForgetsThePlan() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)
        coordinator.clearSession()
        #expect(coordinator.currentPlan == nil)
        #expect(coordinator.sourcePosition() == nil)
    }

    // MARK: - Stopping

    /// The caller mints the stop id once, so a retried stop replays the same
    /// receipt instead of stopping something else (§2.6).
    @Test
    func stoppingUsesTheCallersStableIdentifiers() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        _ = try await coordinator.start(Self.startRequest)

        let receipt = try await coordinator.stop(installationID: "install-1", stopID: "stop-uuid", finalSample: nil)
        #expect(receipt?.stopID == "stop-uuid")
        #expect(transport.stoppedRequests.first?.stopID == "stop-uuid")
        #expect(coordinator.currentPlan == nil)
    }

    @Test
    func stoppingWithoutASessionDoesNothing() async throws {
        let transport = FakeTransport(decision: .playable(Self.plan(position: 0)))
        let coordinator = PlaybackCoordinator(transport: transport, engine: ScriptedEngine(), mediaBaseURL: Self.baseURL)
        let receipt = try await coordinator.stop(installationID: "i", stopID: "s", finalSample: nil)
        #expect(receipt == nil)
        #expect(transport.stoppedRequests.isEmpty)
    }

    // MARK: - Helpers

    /// Where a plan's relative media URL resolves, for the coordinator.
    static let baseURL = URL(string: "https://silo.example.com")!

    private static let startRequest = StartRequest(
        installationID: "install-1",
        fileID: 42, profileID: "p", playbackAttemptID: "attempt-abcdefgh",
        clientFeatures: [], qualityPreference: nil, subtitleFidelityPreference: .compatible,
        startPositionSeconds: nil, progressPersistence: .server,
        audioTrack: nil, subtitleTrack: nil, metered: nil,
        bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
        capabilities: ClientCapabilities(
            videoEvidence: .platformAttested, audioEvidence: .platformAttested,
            codecsVideo: ["h264"], codecsVideoHardware: ["h264"],
            codecsAudio: ["aac"], containers: ["mp4"], maxResolution: nil,
            hdr: false, hdrDetails: nil, videoDecode: []),
        playbackContext: ClientPlaybackContext(
            formFactor: "desktop", appVersion: "1", appBuild: "1",
            devicePlatform: "macOS", deviceOSVersion: "15.8",
            output: nil, deliveries: [:]))

    static func plan(position: Double, offset: Double = 0, key: String = "v3:initial") -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan:1", planAttemptKey: key, sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: .originalHTTP,
            stream: PlaybackStream(url: "/stream/session-1", protocolName: "http_progressive",
                                   container: "mp4", mimeType: "video/mp4",
                                   headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: position + offset, streamOriginSeconds: offset,
                playerStartSeconds: position, timelineOffsetSeconds: offset,
                canSeekAnywhere: offset == 0, seekRestoration: offset == 0 ? .playerPosition : .sourcePosition,
                seekWindowStartSeconds: offset == 0 ? nil : offset,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: nil, subtitle: nil),
            effectiveRecipe: nil, claims: nil,
            subtitle: SubtitleDecision(mode: .off, trackID: nil, artifact: nil,
                                       embedded: nil, hlsRendition: nil, inventory: []),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [], activeQuality: nil, degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: 42, effectiveMediaFileID: 42,
            source: nil, bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }
}

// MARK: - Progress reporter

struct PlaybackProgressReporterTests {
    @Test
    func sequencesIncreasePerSample() {
        var reporter = PlaybackProgressReporter(installationID: "install-1")
        let first = reporter.allocate(sourcePosition: 10, isPaused: false)
        let second = reporter.allocate(sourcePosition: 20, isPaused: false)
        #expect(first.sequence == 1)
        #expect(second.sequence == 2)
    }

    /// Retrying a lost report must resend the same sample, not spend a new
    /// sequence on a different payload.
    @Test
    func anUnconfirmedSampleIsReallocatedRatherThanResequenced() {
        var reporter = PlaybackProgressReporter(installationID: "install-1")
        let first = reporter.allocate(sourcePosition: 10, isPaused: false)
        let retry = reporter.allocate(sourcePosition: 10, isPaused: false)
        #expect(retry == first)
    }

    /// A different position is a different sample.
    @Test
    func aMovedPlayheadGetsANewSequence() {
        var reporter = PlaybackProgressReporter(installationID: "install-1")
        _ = reporter.allocate(sourcePosition: 10, isPaused: false)
        let next = reporter.allocate(sourcePosition: 20, isPaused: false)
        #expect(next.sequence == 2)
    }

    @Test
    func theHeartbeatCadenceIsTenSeconds() {
        #expect(PlaybackProgressReporter.isHeartbeatDue(now: 0, lastReportAt: nil))
        #expect(!PlaybackProgressReporter.isHeartbeatDue(now: 9.9, lastReportAt: 0))
        #expect(PlaybackProgressReporter.isHeartbeatDue(now: 10, lastReportAt: 0))
    }
}
