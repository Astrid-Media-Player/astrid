//
//  FullScreenLiveSupport.swift
//  AstridTests
//
//  Support for the live full-screen playback integration test: the
//  environment, scripted engine, recording transport and admin API observer.
//

import AppKit
import Foundation

@testable import Astrid

// MARK: - Live environment

/// The live-server settings the test reads from the process environment.
struct FullScreenLiveEnvironment: Sendable {
    let baseURL: URL
    let accessToken: String
    let profileID: String
    let itemID: String

    static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> FullScreenLiveEnvironment? {
        guard let rawURL = environment["ASTRID_TEST_SILO_BASE_URL"], let url = URL(string: rawURL),
              let token = environment["ASTRID_TEST_SILO_TOKEN"], !token.isEmpty,
              let profile = environment["ASTRID_TEST_SILO_PROFILE_ID"],
              let item = environment["ASTRID_TEST_SILO_ITEM_ID"] else { return nil }
        return FullScreenLiveEnvironment(baseURL: url, accessToken: token, profileID: profile, itemID: item)
    }
}

/// One live row from `GET /api/v2/admin/sessions`.
struct LiveServerLiveSession: Decodable, Sendable {
    let sessionID: String
    let mediaFileID: String
    let positionSeconds: Double
    let isPaused: Bool
    /// When `positionSeconds` was observed. The server syncs a live row's
    /// position on its periodic pass, so while the session plays the
    /// player is near `positionSeconds` plus the time since this instant
    /// (the documented reading of `position_updated_at`).
    let positionUpdatedAt: String?
    let subtitle: LiveServerSessionSubtitle?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case mediaFileID = "media_file_id"
        case positionSeconds = "position_seconds"
        case positionUpdatedAt = "position_updated_at"
        case isPaused = "is_paused"
        case subtitle
    }

    /// The position the server's row says playback is at: the synced
    /// position advanced by the time since it was observed while the
    /// session plays.
    func effectivePositionSeconds(now: Date = Date()) -> Double {
        guard !isPaused, let positionUpdatedAt,
              let observed = Self.iso8601.date(from: positionUpdatedAt) else {
            return positionSeconds
        }
        return positionSeconds + max(0, now.timeIntervalSince(observed))
    }

    private static let iso8601 = ISO8601DateFormatter()
}

/// The subtitle block on a live server session row.
struct LiveServerSessionSubtitle: Decodable, Sendable {
    let trackID: String?
    let language: String?
    let source: String?
    let delivery: String?

    enum CodingKeys: String, CodingKey {
        case trackID = "track_id"
        case language, source, delivery
    }
}

struct LiveServerSessionsPage: Decodable, Sendable {
    let items: [LiveServerLiveSession]
}

struct LiveServerHistoryEntry: Decodable, Sendable {
    let sessionID: String
    let endReason: String?
    enum CodingKeys: String, CodingKey { case sessionID = "session_id", endReason = "end_reason" }
}

// MARK: - Test doubles around the real wire

/// One scripted engine that stands in for AVPlayer/AetherEngine: it records
/// every load, play, pause and seek the session requests, and lets the test
/// report the events a real player would (playing, position ticks). "Loaded
/// once and never paused" is the playback-continuity assertion; the media
/// itself is not decoded (that is a manual check per TESTING.md §10).
@MainActor
final class FullScreenLiveEngine: PlaybackEngine {
    private(set) var loadedPlans: [PlaybackPlan] = []
    private(set) var seeks: [Double] = []
    private(set) var playCalls = 0
    private(set) var pauseCalls = 0
    private(set) var position: Double = 0
    private var handler: (@Sendable (PlaybackEngineEvent) -> Void)?

    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        loadedPlans.append(plan)
        position = plan.timeline.playerStartSeconds
    }
    func seek(toPlayerPosition seconds: Double) async {
        seeks.append(seconds)
        position = seconds
    }
    func play() { playCalls += 1 }
    func pause() { pauseCalls += 1 }
    func currentPlayerPosition() -> Double { position }
    func audioTrackOptions() async -> [AudioTrackOption] { [] }
    func selectSubtitle(_ track: SubtitleTrack?) async {}
    func selectAudio(_ track: TrackIdentity?) async {}

    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) {
        self.handler = handler
    }

    /// Emits an engine event to the session, as the player would.
    func emit(_ event: PlaybackEngineEvent) {
        handler?(event)
    }

    /// Reports the player clock at `seconds` and tells the session, as the
    /// engine's periodic tick does.
    func tick(to seconds: Double) {
        position = seconds
        emit(.position(seconds))
    }
}

/// The real `PlaybackAPIClient` with every request recorded: the test's
/// servers are the real one, but the test also wants to see what the session
/// asked the server for (the `track_change` and `output_change` replans) and
/// what the server answered.
nonisolated final class RecordingTransport: PlaybackTransport, @unchecked Sendable {
    let base: PlaybackAPIClient
    private let lock = NSLock()
    private(set) var replans: [ReplanRequest] = []
    private(set) var progressSamples: [ProgressSample] = []
    private(set) var replanOutcomes: [Result<PlaybackDecision, PlaybackTransportError>] = []
    private(set) var stops: [StopRequest] = []

    init(base: PlaybackAPIClient) {
        self.base = base
    }

    func capabilities() async throws -> PlaybackCapabilities { try await base.capabilities() }
    func start(_ request: StartRequest) async throws -> PlaybackDecision { try await base.start(request) }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        lock.withLock { replans.append(request) }
        do {
            let decision = try await base.replan(request)
            lock.withLock { replanOutcomes.append(.success(decision)) }
            return decision
        } catch {
            let mapped = (error as? PlaybackTransportError) ?? .unavailable
            lock.withLock { replanOutcomes.append(.failure(mapped)) }
            throw error
        }
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        let receipt = try await base.reportProgress(sample, sessionID: sessionID)
        lock.withLock { progressSamples.append(sample) }
        return receipt
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        lock.withLock { stops.append(request) }
        return try await base.stop(request, sessionID: sessionID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws { try await base.reportRouteEvent(event) }
    func fetchSubtitle(artifactURL: String) async throws -> Data { try await base.fetchSubtitle(artifactURL: artifactURL) }
    func playbackConnection() async throws -> PlaybackConnection { try await base.playbackConnection() }
    func resetLearnedLimit() async throws { try await base.resetLearnedLimit() }
    func reportBandwidthProbe(_ result: BandwidthProbeResult) async throws { try await base.reportBandwidthProbe(result) }
    func probe(probeURL: String, targetKbps: Int?, manual: Bool) async throws -> BandwidthProbeOutcome {
        try await base.probe(probeURL: probeURL, targetKbps: targetKbps, manual: manual)
    }
}

/// The live server's view of a playback session, read through the documented
/// admin API: `GET /api/v2/admin/sessions` (live rows) and
/// `GET /api/v2/admin/playback-history/{id}` (finalized entries).
@MainActor
struct LiveServerSessionObserver {
    let baseURL: URL
    let accessToken: String
    let session: URLSession

    typealias LiveSession = LiveServerLiveSession
    typealias LiveSessionsPage = LiveServerSessionsPage
    typealias HistoryEntry = LiveServerHistoryEntry

    init(baseURL: URL, accessToken: String) {
        self.baseURL = baseURL
        self.accessToken = accessToken
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: configuration)
    }

    func liveSession(id: String) async throws -> LiveSession? {
        let sessionsURL = SiloRequestURL.make(path: "/api/v2/admin/sessions", baseURL: baseURL)
        var components = URLComponents(url: sessionsURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "limit", value: "100")]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "LiveServerSessionObserver", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "GET /api/v2/admin/sessions failed: \(body)"])
        }
        let page = try JSONDecoder().decode(LiveSessionsPage.self, from: data)
        return page.items.first { $0.sessionID == id }
    }

    func historyEntry(id: String) async throws -> HistoryEntry? {
        let url = SiloRequestURL.make(path: "/api/v2/admin/playback-history/\(id)", baseURL: baseURL)
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "LiveServerSessionObserver", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "GET playback-history failed: \(body)"])
        }
        return try JSONDecoder().decode(HistoryEntry.self, from: data)
    }
}
