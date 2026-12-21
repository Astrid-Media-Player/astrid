//
//  AdminHeartbeatModel.swift
//  Astrid
//

import Foundation
import Observation

/// Watches the server's live playback for an acting administrator.
///
/// Polled rather than streamed: `/admin/sessions/summary` is a small read made
/// for exactly this, and a socket would be a second connection to keep and
/// resubscribe. Polling is bounded, though: one request at a time, a pause when
/// nobody is looking, and a slower cadence after a refusal so a bad read cannot
/// turn into a flood.
///
/// The read requires the acting administrator (Silo's `acting_admin` gate): the
/// admin role on the household's primary profile. On any other profile nothing
/// is asked and nothing is shown — the model stays `.unavailable`.
@MainActor
@Observable
final class AdminHeartbeatModel {
    enum State: Equatable {
        /// The account is not an acting administrator: nothing is asked,
        /// nothing shown.
        case unavailable
        case idle
        case loaded(PlaybackSummary)
        case failed(LoadFailure)
    }

    private(set) var state: State = .unavailable
    /// Whether the activity dialog is open, so polling can keep up while it is.
    var isShowingActivity = false

    /// How often to ask while someone is watching, and while nobody is.
    static let activeInterval: Duration = .seconds(10)
    static let quietInterval: Duration = .seconds(30)
    /// After a refusal, wait longer: the read may be rate limited or the server
    /// unwell.
    static let failedInterval: Duration = .seconds(60)

    @ObservationIgnored private let client: any AdminActivityReading
    /// Whether the signed-in account is acting as administrator on the profile
    /// now watching. When false the heartbeat asks nothing.
    @ObservationIgnored private let isActingAdministrator: Bool
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// Set when the window is not visible, so a hidden app does not poll.
    @ObservationIgnored private var isSuspended = false

    init(
        client: any AdminActivityReading,
        isActingAdministrator: Bool = true,
        scope: @escaping @MainActor () async -> ProfileScope?
    ) {
        self.client = client
        self.isActingAdministrator = isActingAdministrator
        self.scope = scope
        if !isActingAdministrator {
            state = .unavailable
        }
    }

    deinit {
        pollTask?.cancel()
    }

    /// Live playback sessions on the server, as the summary lists them.
    var streams: [PlaybackSession] {
        guard case .loaded(let summary) = state else { return [] }
        return summary.sessions
    }

    /// How many streams are live on the server: the summary's total count,
    /// which includes every matching observation even when its sample is capped.
    var watching: Int {
        guard case .loaded(let summary) = state else { return 0 }
        return max(summary.count, summary.sessions.count)
    }

    /// Whether there is anything worth a pill.
    var hasActivity: Bool { watching > 0 }

    /// Whether the account is not an acting administrator.
    var isUnavailable: Bool { state == .unavailable }

    /// Starts polling. Calling it twice does nothing; an account that is not an
    /// acting administrator never polls.
    func start() {
        guard isActingAdministrator, pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollOnce()
                guard let interval = self?.nextInterval() else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Pause polling while the window is hidden, and ask again as soon as it
    /// comes back, so a returning window is not showing stale numbers.
    func setSuspended(_ suspended: Bool) {
        isSuspended = suspended
        if !suspended, isActingAdministrator {
            Task { await pollOnce() }
        }
    }

    /// One read. Public so the dialog can refresh on open.
    func refresh() async {
        await pollOnce()
    }

    private func pollOnce() async {
        guard isActingAdministrator, !isSuspended else { return }
        guard let scope = await scope() else {
            state = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let summary = try await client.playbackSummary(scope)
            // A 403 already means "not an acting administrator"; anything else
            // is reported and retried more slowly.
            state = .loaded(summary)
        } catch let error as SiloAPIError where Self.isNotActingAdministrator(error) {
            state = .unavailable
            // Nothing to poll for: the profile cannot ask.
            stop()
        } catch {
            state = .failed(LoadFailure.describe(error))
        }
    }

    private func nextInterval() -> Duration {
        switch state {
        case .unavailable: Self.failedInterval
        case .idle: Self.quietInterval
        case .failed: Self.failedInterval
        case .loaded: hasActivity || isShowingActivity ? Self.activeInterval : Self.quietInterval
        }
    }

    /// The admin routes answer `403` to a caller that is not an acting
    /// administrator, which is an answer rather than a fault.
    static func isNotActingAdministrator(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 403 }
        return false
    }
}

/// The admin read behind the heartbeat.
nonisolated protocol AdminActivityReading: Sendable {
    /// `getAdminPlaybackSummary`: who is watching now.
    func playbackSummary(_ scope: ProfileScope) async throws -> PlaybackSummary
}

extension HomeClient: AdminActivityReading {
    func playbackSessions(_ scope: ProfileScope) async throws -> [PlaybackSession] {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .adminPlaybackSessions, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "limit", value: "100")]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: AdminPlaybackSessionsPage.self).items
    }

    func playbackSummary(_ scope: ProfileScope) async throws -> PlaybackSummary {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .adminPlaybackSummary, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        // The server's largest bounded sample (limit 1–100); the summary is
        // not paginated and its count still includes every matching session.
        components?.queryItems = [URLQueryItem(name: "limit", value: "100")]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: PlaybackSummary.self)
    }
}
