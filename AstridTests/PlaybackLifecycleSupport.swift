//
//  PlaybackLifecycleSupport.swift
//  AstridTests
//
//  A server and an engine that answer when a test says so.
//

import Foundation

@testable import Astrid

/// A Silo that gives every start its own session and can hold an answer back,
/// even from a caller that was cancelled, as a request already sent does.
final class HeldTransport: PlaybackTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded = Recorded()
    private var held: Set<Call> = []
    private var waiting: [Call: [CheckedContinuation<Void, Never>]] = [:]

    enum Call { case start, replan }

    struct Recorded {
        var starts: [StartRequest] = []
        var replans: [ReplanRequest] = []
        var stops: [(sessionID: String, request: StopRequest)] = []
        var events: [RouteEvent] = []
    }

    var installationID = "install-1"
    var startAnswers: [Result<PlaybackDecision, PlaybackTransportError>] = []
    var replanAnswers: [Result<PlaybackDecision, PlaybackTransportError>] = []
    var progressError: PlaybackTransportError?

    var starts: [StartRequest] { lock.withLock { recorded.starts } }
    var replans: [ReplanRequest] { lock.withLock { recorded.replans } }
    var stops: [(sessionID: String, request: StopRequest)] { lock.withLock { recorded.stops } }
    var events: [RouteEvent] { lock.withLock { recorded.events } }

    func hold(_ call: Call) { lock.withLock { _ = held.insert(call) } }

    func release(_ call: Call) {
        let continuations = lock.withLock {
            held.remove(call)
            return waiting.removeValue(forKey: call) ?? []
        }
        continuations.forEach { $0.resume() }
    }

    private func pass(_ call: Call) async {
        await withCheckedContinuation { continuation in
            let isHeld = lock.withLock {
                guard held.contains(call) else { return false }
                waiting[call, default: []].append(continuation)
                return true
            }
            if !isHeld { continuation.resume() }
        }
    }

    func capabilities() async throws -> PlaybackCapabilities {
        PlaybackCapabilities(
            installationID: installationID, revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_summary_v1", "playback_route_diagnostics"], deliveries: [])
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        let (number, answer) = lock.withLock {
            recorded.starts.append(request)
            return (recorded.starts.count, startAnswers.isEmpty ? nil : startAnswers.removeFirst())
        }
        await pass(.start)
        return try answer?.get()
            ?? .playable(.lifecycle("session-\(number)", position: request.startPositionSeconds ?? 0))
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        let (number, answer) = lock.withLock {
            recorded.replans.append(request)
            return (recorded.replans.count, replanAnswers.isEmpty ? nil : replanAnswers.removeFirst())
        }
        await pass(.replan)
        return try answer?.get() ?? .playable(
            .lifecycle(request.sessionID, plan: "replan-\(number)", position: request.positionSeconds ?? 0))
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        if let progressError { throw progressError }
        return .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        lock.withLock { recorded.stops.append((sessionID, request)) }
        return StopReceipt(outcome: "stopped", stopID: request.stopID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws { lock.withLock { recorded.events.append(event) } }
    func fetchSubtitle(artifactURL: String) async throws -> Data { Data("WEBVTT\n\n".utf8) }
}

extension PlaybackPlan {
    static func lifecycle(
        _ session: String, plan: String? = nil, position: Double, audio: Int = 0,
        delivery: PlaybackDelivery = .transcodeHLS, quality: String? = nil
    ) -> PlaybackPlan {
        PlaybackPlan(
            planID: plan ?? "plan-\(session)", planAttemptKey: "v3:\(plan ?? session)", sessionID: session,
            expiresAt: "", delivery: delivery,
            stream: PlaybackStream(
                url: "/stream/\(plan ?? session)", protocolName: nil, container: nil, mimeType: nil,
                headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: 0, streamOriginSeconds: 0, playerStartSeconds: position,
                timelineOffsetSeconds: 0, canSeekAnywhere: false, seekRestoration: .playerPosition,
                seekWindowStartSeconds: nil, seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: TrackIdentity(id: "file:42:audio:\(audio)", index: audio), subtitle: nil),
            effectiveRecipe: nil, claims: nil,
            subtitle: SubtitleDecision(
                mode: .off, trackID: nil, artifact: nil, embedded: nil, hlsRendition: nil, inventory: [lifecycleSubtitle]),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [("1080p", 8000), ("720p", 4000), ("480p", 1500)].map {
                QualityRung(label: $0.0, displayName: nil, height: nil, bitrateKbps: $0.1, preservesSource: false)
            },
            activeQuality: quality, degradationWarnings: [], decisionReason: "",
            requestedMediaFileID: 42, effectiveMediaFileID: 42,
            source: MediaSource(
                mediaFileID: 42, container: nil, videoCodec: nil, width: nil, height: nil,
                bitrateKbps: 8000, dynamicRange: nil, durationSeconds: 7200),
            bandwidthLimit: nil, mediaTransport: .regular, playbackMethod: nil, adaptationReasons: [])
    }

    static let lifecycleSubtitle = SubtitleTrack(
        trackID: "file:42:subtitle:3", combinedIndex: 3, source: .external, codec: "vtt", language: "en",
        label: "English", isForced: false, isDefault: false, isHearingImpaired: false, delivery: .sidecar,
        url: "/subtitles/3.vtt", fontBundleURL: nil, streamIndex: nil, containerTrackID: nil,
        isNativelySelectable: false, hlsRendition: nil, isUnplayable: false, storedSubtitleID: nil)
}

/// An engine that can hold a load, and switches audio only when told to.
@MainActor
final class HeldEngine: PlaybackEngine {
    private(set) var loaded: [PlaybackPlan] = []
    private(set) var playCalls = 0
    private(set) var playing = false
    var loadError: Error?
    var audio: [AudioTrackOption] = []
    private(set) var askedAudio: Int?
    var headroom: Int?
    private var holdsLoad = false
    private var waiting: CheckedContinuation<Void, Never>?
    private var handler: (@Sendable (PlaybackEngineEvent) -> Void)?

    func holdNextLoad() { holdsLoad = true }

    func releaseLoad() {
        waiting?.resume()
        waiting = nil
    }

    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        loaded.append(plan)
        if holdsLoad {
            holdsLoad = false
            await withCheckedContinuation { waiting = $0 }
        }
        if let loadError { throw loadError }
    }

    func seek(toPlayerPosition seconds: Double) async {}
    func play() {
        playCalls += 1
        playing = true
    }

    func pause() { playing = false }
    func currentPlayerPosition() -> Double { 0 }
    func audioTrackOptions() async -> [AudioTrackOption] { audio }
    func headroomKbps(cleanPlayedMs: Int) -> Int? { headroom }
    func selectSubtitle(_ track: SubtitleTrack?) async {}
    func selectAudio(_ track: TrackIdentity?) async { askedAudio = track?.index }
    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) { self.handler = handler }
    func send(_ event: PlaybackEngineEvent) { handler?(event) }

    func confirmAudio(_ index: Int) {
        audio = audio.map {
            AudioTrackOption(index: $0.index, id: $0.id, name: $0.name, language: nil, isSelected: $0.index == index)
        }
    }
}

@MainActor
struct LifecycleHarness {
    let session: PlayerSession
    let engine = HeldEngine()
    var model: PlayerModel { session.model }

    init(_ transport: any PlaybackTransport) {
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        session = PlayerSession(
            model: PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1"), engine: router,
            coordinator: PlaybackCoordinator(
                transport: transport, engine: router, mediaBaseURL: PlaybackCoordinatorTests.baseURL),
            nowPlaying: PlayerNowPlaying(), installationID: "install-1", transport: transport,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context,
            serverFeatures: ["playback_plan_summary_v1", "playback_route_diagnostics"])
    }

    static func request(at position: Double? = 600, quality: String? = "auto") -> StartRequest {
        StartRequest(
            installationID: "install-1", fileID: 42, profileID: "p", playbackAttemptID: "attempt-aaaaaaaa",
            clientFeatures: [], qualityPreference: quality, subtitleFidelityPreference: .compatible,
            startPositionSeconds: position, progressPersistence: .server, audioTrack: nil, subtitleTrack: nil,
            metered: nil, bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context)
    }

    /// Reports a moving picture, as a real engine does once it plays.
    func showPicture(at position: Double = 600) {
        engine.send(.firstFrame)
        engine.send(.position(position))
        engine.send(.position(position + 0.5))
    }
}
