//
//  RealtimeEventsModel.swift
//  Astrid
//
//  The session-level realtime events connection to Silo's events socket
//  (`docs/realtime-api.md`): one persistent WebSocket per signed-in profile,
//  started as soon as a profile's Home is active and kept alive independently
//  of any Astrid action. It carries the documented channels Astrid listens to:
//
//  * `catalog` (available to every authenticated profile): `catalog.item.changed`
//    per item — `metadata_updated` when Silo wrote an item's metadata (its
//    per-item processing finished) and `added`/`removed`/`files_changed` for
//    administrators — and the library events every profile receives
//    (`CatalogChange`). These events are origin-independent: a scan started by
//    Astrid, Silo's scheduler, the API or any other server-side process arrives
//    the same way.
//  * `scans` (acting administrator only): the library-level scan lifecycle, fed
//    to `LibraryAdminModel` for the sidebar indicator. Scan events are never
//    used as per-item metadata state.
//  * `user_state` (the acting profile; offered to every authenticated profile
//    with a profile binding): `user_state.changed` for the profile's watch
//    state. A stop's finalized writes carry `playback_stopped: true`, the
//    documented signal to re-read Continue Watching and Next Up promptly
//    (`docs/realtime-api.md`, "Playback stop events"); the shell forwards
//    those as `playback.progressChanged` so the browsing screen refreshes at
//    once.
//  * `user_settings` (every authenticated account): `user_settings.changed`
//    names a changed setting, never its value.
//  * `sessions` and `jobs` (acting administrator only): cues to read the
//    server's activity and running jobs again (`AdminRealtimeEvents`).
//
//  Silo ends every connection after five minutes, so a replacement is opened
//  shortly before and nothing is missed. Otherwise the connection reconnects by
//  itself: at once when Silo ended it on purpose, with backoff after a drop. The
//  catalog channel sends no snapshot, so `onConnected` says whether events may
//  have been missed and the open pages need reading again.
//

import Foundation

@MainActor
@Observable
final class RealtimeEventsModel {
    /// The events socket client. Injectable so tests can script the stream;
    /// production uses the live WebSocket events client.
    @ObservationIgnored var client: (any ScanRealtimeStreaming)?
    /// The profile scope the connection acts as (the selected profile's).
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    /// Waits between reconnect attempts (injectable for tests).
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    /// `catalog.item.changed`: one item's catalog/metadata state changed.
    @ObservationIgnored var onCatalogItemChanged: (@MainActor (CatalogItemChangedEvent) -> Void)?
    /// Another `catalog` event: a library, or an item in it, changed.
    @ObservationIgnored var onCatalogChanged: (@MainActor (CatalogChange) -> Void)?
    /// `user_state.changed`: the acting profile's watch state changed
    /// (`playback_stopped` marks a playback stop's finalized writes).
    @ObservationIgnored var onUserStateChanged: (@MainActor (UserStateChangedEvent) -> Void)?
    /// `user_settings.changed`: a setting changed on some client.
    @ObservationIgnored var onUserSettingsChanged: (@MainActor (UserSettingsChangedEvent) -> Void)?
    /// `download` on `user_state`: a managed download became ready or failed.
    @ObservationIgnored var onDownloadEvent: (@MainActor (DownloadRealtimeEvent) -> Void)?
    /// The subscription is live. The argument is true when events may have
    /// been missed since the session's pages were read.
    @ObservationIgnored var onConnected: (@MainActor (_ missedEvents: Bool) -> Void)?
    /// The connection was replaced before its lifetime ran out, and no event
    /// was missed.
    @ObservationIgnored var onRenewed: (@MainActor () -> Void)?
    /// The server offers this session no events socket. Nothing reconnects
    /// until `reset()`, so the listener must find changes another way.
    @ObservationIgnored var onUnavailable: (@MainActor () -> Void)?
    /// A `tv` frame: the profile's schedule or lineup changed, or one of its
    /// live sessions ended.
    @ObservationIgnored var onTVEvent: (@MainActor (TVRealtimeEvent) -> Void)?
    /// A `sessions` or `jobs` frame, for the acting administrator.
    @ObservationIgnored var onAdminChanged: (@MainActor (AdminRealtimeChange) -> Void)?
    /// The active scans snapshot sent when the `scans` subscription begins.
    @ObservationIgnored var onScanSnapshot: (@MainActor ([ScanRunEvent]) -> Void)?
    /// One `scan.*` status change on the `scans` channel.
    @ObservationIgnored var onScanEvent: (@MainActor (ScanRunEvent) -> Void)?

    /// The longest wait between reconnect attempts.
    static let maximumBackoffSeconds = 30
    /// The wait after a refused credential, as Silo's web client uses.
    static let credentialRetrySeconds = 30
    /// Reconnects without a wait are at least this far apart, so a server that
    /// keeps ending new connections is backed off instead of hammered.
    private static let immediateSpacing = Duration.seconds(10)

    /// How long before the end of its lifetime a connection is replaced.
    static let renewalLead = Duration.seconds(30)
    /// How long both sockets stay open, so events already on their way down the
    /// old one arrive.
    static let renewalOverlap = Duration.seconds(2)
    /// Every this many renewals counts as a reconnect: half an hour at Silo's
    /// five-minute lifetime.
    static let renewalsPerRefresh = 6

    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// Whether a connection of this session ended, or could not be opened,
    /// since the last time it was live.
    @ObservationIgnored private var missedEvents = false
    /// Renewals since the pages were last read again.
    @ObservationIgnored private var quietRenewals = 0

    init(
        scope: @escaping @MainActor () async -> ProfileScope?,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.scope = scope
        self.sleep = sleep
    }

    deinit {
        runTask?.cancel()
    }

    /// Whether the connection currently has a live session.
    private(set) var isConnected = false
    /// Whether the server refused this session the events channel or the
    /// service is not configured: stop asking until reset.
    private(set) var isUnavailable = false

    /// Starts the persistent events connection. Idempotent: a second call
    /// while running does nothing; a refused/unsupported server is not asked
    /// again until `reset()`.
    func start() {
        guard runTask == nil, !isUnavailable else { return }
        let streaming = client ?? WebSocketScanRealtimeClient()
        runTask = Task { [weak self] in
            await self?.run(streaming)
        }
    }

    /// Replaces a connection that may have died unnoticed (the Mac slept).
    func reconnect() {
        guard runTask != nil, !isUnavailable else { return }
        runTask?.cancel()
        runTask = nil
        isConnected = false
        missedEvents = true
        start()
    }

    /// Stops the connection and forgets refusal state (sign-out, profile
    /// change). The next `start()` opens a fresh connection.
    func reset() {
        runTask?.cancel()
        runTask = nil
        isConnected = false
        isUnavailable = false
        missedEvents = false
        quietRenewals = 0
    }

    /// The wait before the next attempt after `failures` in a row: 1, 2, 4 …
    /// capped, less up to half at random so the clients a restart dropped do
    /// not all return together.
    static func backoff(failures: Int) -> Duration {
        let step = min(Double(1 << min(failures, 5)), Double(maximumBackoffSeconds))
        return .seconds(step * Double.random(in: 0.5...1))
    }

    private func run(_ streaming: any ScanRealtimeStreaming) async {
        // Failures in a row. Only a confirmed subscription clears it: a proxy
        // can issue tickets and still refuse every socket.
        var failures = 0
        var lastImmediate: ContinuousClock.Instant?
        while !Task.isCancelled {
            guard let scope = await scope() else {
                // No scope yet (profile leaving): wait briefly and check again.
                try? await sleep(Self.backoff(failures: failures))
                failures += 1
                continue
            }
            let (end, wasLive) = await connect(streaming, scope)
            if wasLive { failures = 0 }
            // A cancelled run has already been replaced: leave its successor's
            // state alone.
            if Task.isCancelled { return }
            isConnected = false
            missedEvents = true
            switch end {
            case .final:
                // Refused or unsupported: stop asking until the session
                // changes (reset) rather than looping.
                isUnavailable = true
                onUnavailable?()
                return
            case .reconnectNow where lastImmediate.map({ .now - $0 > Self.immediateSpacing }) ?? true:
                lastImmediate = .now
            case .credentialInvalid:
                try? await sleep(.seconds(Self.credentialRetrySeconds))
            case .retryable, .reconnectNow:
                try? await sleep(Self.backoff(failures: failures))
                failures += 1
            }
        }
    }

    /// Runs one connection from ticket to close, returning why it ended and
    /// whether it ever went live.
    private func connect(
        _ streaming: any ScanRealtimeStreaming, _ scope: ProfileScope
    ) async -> (end: ScanRealtimeEnd, wasLive: Bool) {
        do {
            let session = try await streaming.openScanStream(scope)
            guard !Task.isCancelled else {
                session.close()
                return (.retryable, false)
            }
            return await consume(session, streaming)
        } catch let error as SiloAPIError {
            return (Self.end(for: error), false)
        } catch {
            return (.retryable, false)
        }
    }

    /// Forwards a session's updates, and those of each replacement opened
    /// before its lifetime ran out, until one ends without a successor or the
    /// task is cancelled. Returns why it ended and whether it ever went live.
    private func consume(
        _ first: ScanRealtimeSession, _ streaming: any ScanRealtimeStreaming
    ) async -> (end: ScanRealtimeEnd, wasLive: Bool) {
        var session = first
        var wasLive = false
        while true {
            let renewal = Renewal()
            let renewing = Task { [weak self, session] in
                await self?.renew(session, streaming, into: renewal)
            }
            let end = await forwardUpdates(of: session, wasLive: &wasLive)
            renewing.cancel()
            session.close()
            guard !Task.isCancelled, let successor = renewal.successor else {
                renewal.successor?.close()
                return (end ?? .retryable, wasLive)
            }
            session = successor
            wasLive = true
            isConnected = true
            // A socket that ended by itself may not have delivered everything.
            adoptRenewal(missedEvents: end != nil)
        }
    }

    /// Forwards one session's updates until its stream finishes. Nil when it
    /// was closed from this side.
    private func forwardUpdates(of session: ScanRealtimeSession, wasLive: inout Bool) async -> ScanRealtimeEnd? {
        var end: ScanRealtimeEnd?
        for await update in session.updates {
            if Task.isCancelled { break }
            switch update {
            case .subscribed:
                wasLive = true
                isConnected = true
                let missed = missedEvents
                missedEvents = false
                if missed { quietRenewals = 0 }
                onConnected?(missed)
            case .ended(let reason):
                end = reason
            default:
                forward(update)
            }
        }
        return end
    }

    // MARK: - Renewal

    /// The confirmed replacement for a connection about to reach its lifetime.
    @MainActor
    private final class Renewal {
        var successor: ScanRealtimeSession?
    }

    /// Opens a replacement shortly before the server ends `session`, and closes
    /// `session` once the replacement is subscribed. The overlap leaves no
    /// moment without a subscription, so the pages need no reading again. An
    /// event can arrive on both sockets, which only repeats a refresh. When no
    /// replacement can be opened, `session` runs out and is reconnected as usual.
    private func renew(
        _ session: ScanRealtimeSession, _ streaming: any ScanRealtimeStreaming, into renewal: Renewal
    ) async {
        guard let lifetime = session.lifetime, lifetime > Self.renewalLead * 2 else { return }
        do {
            try await sleep(lifetime - Self.renewalLead)
            guard let scope = await scope() else { return }
            let successor = try await streaming.openScanStream(scope)
            // The first frame that matters is the confirmation. The rest stay in
            // the stream until the old socket has been read out.
            var updates = successor.updates.makeAsyncIterator()
            guard await updates.next() == .subscribed, !Task.isCancelled else {
                successor.close()
                return
            }
            renewal.successor = successor
            try await sleep(Self.renewalOverlap)
            session.close()
        } catch {}
    }

    private func adoptRenewal(missedEvents missed: Bool) {
        quietRenewals += 1
        // Silo drops events for a connection that falls behind and does not say
        // so, so now and then everything is read again regardless.
        if missed || quietRenewals >= Self.renewalsPerRefresh {
            quietRenewals = 0
            onConnected?(true)
        } else {
            onRenewed?()
        }
    }

    /// Hands one channel's frame to whoever listens for it.
    private func forward(_ update: ScanRealtimeUpdate) {
        switch update {
        case .snapshot(let runs): onScanSnapshot?(runs)
        case .event(let run): onScanEvent?(run)
        case .catalogItemChanged(let change): onCatalogItemChanged?(change)
        case .catalogChanged(let change): onCatalogChanged?(change)
        case .userStateChanged(let change): onUserStateChanged?(change)
        case .userSettingsChanged(let change): onUserSettingsChanged?(change)
        case .downloadEvent(let event): onDownloadEvent?(event)
        case .tvEvent(let event): onTVEvent?(event)
        case .adminChanged(let change): onAdminChanged?(change)
        case .subscribed, .ended: break
        }
    }

    /// What a refused ticket means: a session without permission, or a server
    /// without the service, is not asked again until reset. A rejected token
    /// is: the request already tried a refresh, which may only have failed for
    /// the moment, and a session that truly ended has no scope to retry with.
    private static func end(for error: SiloAPIError) -> ScanRealtimeEnd {
        guard case .problem(let problem) = error else { return .retryable }
        // The profile's PIN changed. The session either proves the new one or
        // leaves the profile, which ends this connection.
        if problem.code == ProfileVerificationRefusal.problemCode { return .retryable }
        return switch problem.status {
        case 401: .credentialInvalid
        case 403, 404, 501: .final
        default: .retryable
        }
    }
}
