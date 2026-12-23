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
//    administrators. These events are origin-independent: a scan started by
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
//
//  The connection reconnects with backoff after a drop and reports each
//  (re)connect through `onConnected`, which the frontend uses to re-read the
//  listings: the catalog channel sends no snapshot on reconnect, so the
//  listing read (each card's own `status`) is the documented way to reconcile
//  items discovered or finished while the socket was down.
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
    /// `user_state.changed`: the acting profile's watch state changed
    /// (`playback_stopped` marks a playback stop's finalized writes).
    @ObservationIgnored var onUserStateChanged: (@MainActor (UserStateChangedEvent) -> Void)?
    /// `download` on `user_state`: a managed download became ready or failed.
    @ObservationIgnored var onDownloadEvent: (@MainActor (DownloadRealtimeEvent) -> Void)?
    /// The socket connected (first open or a reconnect). The catalog channel
    /// has no snapshot, so the listener should re-read current item state.
    @ObservationIgnored var onConnected: (@MainActor () -> Void)?
    /// The active scans snapshot sent when the `scans` subscription begins.
    @ObservationIgnored var onScanSnapshot: (@MainActor ([ScanRunEvent]) -> Void)?
    /// One `scan.*` status change on the `scans` channel.
    @ObservationIgnored var onScanEvent: (@MainActor (ScanRunEvent) -> Void)?

    /// The longest wait between reconnect attempts.
    static let maximumBackoffSeconds = 30

    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// Whether the server refused this session the events channel or the
    /// service is not configured: stop asking until reset.
    @ObservationIgnored private var unavailable = false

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

    /// Starts the persistent events connection. Idempotent: a second call
    /// while running does nothing; a refused/unsupported server is not asked
    /// again until `reset()`.
    func start() {
        guard runTask == nil, !unavailable else { return }
        guard let client else {
            // No client: use the live WebSocket events client.
            let streaming: any ScanRealtimeStreaming = WebSocketScanRealtimeClient()
            runTask = Task { [weak self] in
                await self?.run(streaming)
            }
            return
        }
        runTask = Task { [weak self] in
            await self?.run(client)
        }
    }

    /// Stops the connection and forgets refusal state (sign-out, profile
    /// change). The next `start()` opens a fresh connection.
    func reset() {
        runTask?.cancel()
        runTask = nil
        isConnected = false
        unavailable = false
    }

    private func run(_ streaming: any ScanRealtimeStreaming) async {
        var backoff = 1
        while !Task.isCancelled {
            guard let scope = await scope() else {
                // No scope yet (profile leaving): wait briefly and check again.
                try? await sleep(.seconds(backoff))
                continue
            }
            let session: ScanRealtimeSession
            do {
                session = try await streaming.openScanStream(scope)
            } catch let error as SiloAPIError where Self.stopsRetrying(error) {
                // The session cannot open the events socket (refused, signed
                // out or unsupported): stop asking until the session changes
                // (reset) rather than looping.
                unavailable = true
                return
            } catch {
                backoff = nextBackoff(backoff)
                try? await sleep(.seconds(backoff))
                continue
            }
            if Task.isCancelled {
                session.close()
                return
            }
            isConnected = true
            backoff = 1
            // Connected (first open or reconnect): the catalog channel sends no
            // snapshot, so tell the listener to re-read current state.
            onConnected?()
            let end = await consume(session)
            session.close()
            isConnected = false
            if Task.isCancelled { return }
            if end == .final {
                unavailable = true
                return
            }
            // Reconnect with a doubling delay (1, 2, 4 … capped).
            backoff = nextBackoff(backoff)
            try? await sleep(.seconds(backoff))
        }
    }

    /// Forwards one live session's updates until it ends or the task is
    /// cancelled, returning why the session ended.
    private func consume(_ session: ScanRealtimeSession) async -> ScanRealtimeEnd {
        var end: ScanRealtimeEnd = .retryable
        for await update in session.updates {
            if Task.isCancelled { break }
            switch update {
            case .snapshot(let runs):
                onScanSnapshot?(runs)
            case .event(let run):
                onScanEvent?(run)
            case .catalogItemChanged(let change):
                onCatalogItemChanged?(change)
            case .userStateChanged(let change):
                onUserStateChanged?(change)
            case .downloadEvent(let event):
                onDownloadEvent?(event)
            case .ended(let reason):
                end = reason
            }
        }
        return end
    }

    private func nextBackoff(_ backoff: Int) -> Int {
        min(backoff * 2, Self.maximumBackoffSeconds)
    }

    /// Whether a refused open means this session should not ask again until
    /// reset: forbidden, credentials rejected, or the capability unsupported.
    private static func stopsRetrying(_ error: SiloAPIError) -> Bool {
        isForbidden(error) || isCredentialError(error) || isUnsupportedCapability(error)
    }

    private static func isForbidden(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 403 }
        return false
    }

    private static func isCredentialError(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 401 }
        return false
    }

    private static func isUnsupportedCapability(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 404 || problem.status == 501 }
        return false
    }
}
