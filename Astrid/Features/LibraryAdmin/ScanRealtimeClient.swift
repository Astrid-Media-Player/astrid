//
//  ScanRealtimeClient.swift
//  Astrid
//
//  The realtime `scans` channel of Silo's events socket: what tells a client
//  exactly when a library scan is accepted, running, completed, failed or
//  cancelled. Silo has no HTTP scan-job resource; the events socket is the
//  documented realtime mechanism for scan state (`docs/realtime-api.md` and
//  `docs/scan-api.md`; the channel publishes `scan.accepted`, `scan.started`,
//  `scan.progress`, `scan.completed`, `scan.failed` and `scan.cancelled`, and
//  sends a snapshot of the active scans when a client subscribes).
//
//  Wire protocol (`silo.events.v2`):
//   1. `POST /api/v2/events/ws-ticket` (profile-scoped) mints a single-use
//      ticket: `{ ticket, expires_in, max_connection_seconds, protocol }`.
//   2. Connect to `GET /api/v2/events/ws` offering the subprotocols
//      `silo.events.v2` then `silo.ticket.<ticket>`.
//   3. The server's `hello` frame lists `available_channels`; send
//      `{ type: "subscribe", request_id, channels: ["scans"] }`.
//   4. Once `subscribed` arrives, events flow. Frames: `snapshot` (`data`: active `ScanRun`s), `event`
//      (`event`: `scan.*`, `data`: one `ScanRun`), `subscribed`, `error`,
//      `access_changed`.
//
//  The `scans` channel is admin-only: a connection opened as the acting
//  administrator's primary profile may subscribe; anyone else is refused by
//  the hello frame's available_channels / a rejected subscription and the
//  stream ends so the caller stops reconnecting.
//

import Foundation

// MARK: - Wire shapes

/// One scan run as the `scans` channel carries it (`events.ScanRun`).
nonisolated struct ScanRunEvent: Decodable, Equatable, Sendable {
    let id: String
    /// `library_id` (the server sends it as a number).
    let libraryID: String
    let mode: String
    let trigger: String
    /// `accepted`, `running`, `completed`, `failed` or `cancelled`.
    let status: String
    let errorMessage: String?

    private enum CodingKeys: String, CodingKey {
        case id, mode, trigger, status
        case libraryID = "library_id"
        case errorMessage = "error_message"
    }

    init(id: String, libraryID: String, mode: String = "library", trigger: String = "", status: String, errorMessage: String? = nil) {
        self.id = id
        self.libraryID = libraryID
        self.mode = mode
        self.trigger = trigger
        self.status = status
        self.errorMessage = errorMessage
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        // The contract types library_id as a number; accept a string too so an
        // additive change never breaks the channel.
        if let number = try? container.decode(Int.self, forKey: .libraryID) {
            libraryID = String(number)
        } else {
            libraryID = try container.decode(String.self, forKey: .libraryID)
        }
        mode = try container.decodeIfPresent(String.self, forKey: .mode) ?? ""
        trigger = try container.decodeIfPresent(String.self, forKey: .trigger) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
    }

    /// Still being worked on: queued or running.
    var isActive: Bool { status == "accepted" || status == "running" }
    var isCompleted: Bool { status == "completed" }
    var isFailed: Bool { status == "failed" }
    var isCancelled: Bool { status == "cancelled" }
    /// The scan reached a final state.
    var isTerminal: Bool { isCompleted || isFailed || isCancelled }
}

/// `catalog.item.changed` on the `catalog` channel: a change to one item.
/// `change` is `metadata_updated` for every subscriber (metadata was written
/// for the item — the per-item processing has produced its outcome), or
/// `added` / `removed` / `files_changed` for an administrator connection.
nonisolated struct CatalogItemChangedEvent: Decodable, Equatable, Sendable {
    let contentID: String
    let change: String
    /// The library the change names, when it names one (absent for an edit
    /// outside one library, such as an artwork edit).
    let libraryID: String?

    private enum CodingKeys: String, CodingKey {
        case contentID = "content_id"
        case change
        case libraryID = "library_id"
    }

    init(contentID: String, change: String, libraryID: String? = nil) {
        self.contentID = contentID
        self.change = change
        self.libraryID = libraryID
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        contentID = try container.decode(String.self, forKey: .contentID)
        change = try container.decodeIfPresent(String.self, forKey: .change) ?? ""
        libraryID = container.siloID(forKey: .libraryID)
    }
}

/// `user_state.changed` on the `user_state` channel: a watch-state change for
/// the acting profile (`docs/realtime-api.md`, "Playback stop events").
/// `playback_stopped` is true only when a playback stop wrote progress,
/// history or watched state — the documented signal to re-read Continue
/// Watching and Next Up promptly instead of waiting for an ordinary refresh.
nonisolated struct UserStateChangedEvent: Decodable, Equatable, Sendable {
    let profileID: String
    let contentID: String?
    let seriesID: String?
    /// `progress`, `favorite`, `watchlist`, `history`, `watched`,
    /// `home_dismissal` or `not_interested`.
    let change: String
    /// True when a playback stop's finalized writes produced this event.
    let playbackStopped: Bool
    let played: Bool?
    let isFavorite: Bool?
    let inWatchlist: Bool?

    private enum CodingKeys: String, CodingKey {
        case profileID = "profile_id"
        case contentID = "content_id"
        case seriesID = "series_id"
        case change
        case playbackStopped = "playback_stopped"
        case played
        case isFavorite = "is_favorite"
        case inWatchlist = "in_watchlist"
    }

    init(
        profileID: String,
        contentID: String? = nil,
        seriesID: String? = nil,
        change: String,
        playbackStopped: Bool = false,
        played: Bool? = nil,
        isFavorite: Bool? = nil,
        inWatchlist: Bool? = nil
    ) {
        self.profileID = profileID
        self.contentID = contentID
        self.seriesID = seriesID
        self.change = change
        self.playbackStopped = playbackStopped
        self.played = played
        self.isFavorite = isFavorite
        self.inWatchlist = inWatchlist
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        profileID = try container.decodeIfPresent(String.self, forKey: .profileID) ?? ""
        contentID = try container.decodeIfPresent(String.self, forKey: .contentID)
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID)
        change = try container.decodeIfPresent(String.self, forKey: .change) ?? ""
        // `playback_stopped` is an optional boolean, omitted for ordinary
        // progress writes.
        playbackStopped = (try? container.decodeIfPresent(Bool.self, forKey: .playbackStopped)) ?? false
        played = try container.decodeIfPresent(Bool.self, forKey: .played)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite)
        inWatchlist = try container.decodeIfPresent(Bool.self, forKey: .inWatchlist)
    }
}

/// `user_settings.changed` on the `user_settings` channel
/// (`docs/realtime-api.md`): which setting changed, never its value.
nonisolated struct UserSettingsChangedEvent: Decodable, Equatable, Sendable {
    let key: String
    let scope: String
}

/// `download` on the `user_state` channel: a prepared download artifact
/// finished or failed (`docs/downloads-api.md` §9.4). Delivery is at most once
/// and only names the row, so the client re-reads its state from the registry.
nonisolated struct DownloadRealtimeEvent: Decodable, Equatable, Sendable {
    let downloadID: String
    let status: String
    let mediaItemID: String?
    let format: String?

    private enum CodingKeys: String, CodingKey {
        case status, format
        case downloadID = "download_id"
        case mediaItemID = "media_item_id"
    }
}

/// A frame the realtime events stream surfaces to the model. The subscription
/// carries these channels of Silo's events socket: `scans` (admin-only: scan
/// acceptance/completion), `catalog` (every subscriber: per-item
/// `catalog.item.changed`, including `metadata_updated`, which tells the
/// frontend an item's metadata processing finished), `user_state` (the acting
/// profile's watch-state changes, carrying `playback_stopped`),
/// `user_settings`, `tv`, and the admin-only `sessions` and `jobs`.
nonisolated enum ScanRealtimeUpdate: Equatable, Sendable {
    /// The server confirmed the subscription: events flow from here on, so a
    /// read started now cannot miss a change.
    case subscribed
    /// The active scans when the subscription began (also sent on reconnect).
    case snapshot([ScanRunEvent])
    /// One scan status change.
    case event(ScanRunEvent)
    /// `catalog.item.changed`: one item's catalog/metadata state changed.
    case catalogItemChanged(CatalogItemChangedEvent)
    /// Another `catalog` event: a library, or an item in it, changed.
    case catalogChanged(CatalogChange)
    /// `user_state.changed`: the acting profile's watch state changed.
    case userStateChanged(UserStateChangedEvent)
    /// `user_settings.changed`: a setting changed on some client.
    case userSettingsChanged(UserSettingsChangedEvent)
    /// `download` on `user_state`: a prepared artifact became ready or failed.
    case downloadEvent(DownloadRealtimeEvent)
    /// A frame on the `tv` channel.
    case tvEvent(TVRealtimeEvent)
    /// A frame on the `sessions` or `jobs` channel.
    case adminChanged(AdminRealtimeChange)
    /// The stream ended, and what the model should do next.
    case ended(ScanRealtimeEnd)
}

/// Why an events session ended, which decides how the model reconnects
/// (`docs/realtime-api.md`, "Close codes").
nonisolated enum ScanRealtimeEnd: Equatable, Sendable {
    /// A network drop, an unnamed close, or `4004` (the server could not check
    /// the credential): reconnect with backoff.
    case retryable
    /// `4001` or an `access_changed` frame, or `4003` (the connection reached
    /// its lifetime): reconnect at once with a new ticket.
    case reconnectNow
    /// `4002`: the credential is no longer good. The next ticket request
    /// refreshes the session, or finds it ended, so wait before asking.
    case credentialInvalid
    /// The server offers this caller none of the channels: stop asking.
    case final

    init(closeCode: Int) {
        switch closeCode {
        case 4001, 4003: self = .reconnectNow
        case 4002: self = .credentialInvalid
        default: self = .retryable
        }
    }
}

/// A live scan realtime session: a stream of updates plus a way to close it.
nonisolated final class ScanRealtimeSession: @unchecked Sendable {
    let updates: AsyncStream<ScanRealtimeUpdate>
    /// How long the server lets the connection live
    /// (`max_connection_seconds`), when it said so.
    let lifetime: Duration?
    private let onClose: @Sendable () -> Void

    init(
        updates: AsyncStream<ScanRealtimeUpdate>, lifetime: Duration? = nil,
        onClose: @escaping @Sendable () -> Void
    ) {
        self.updates = updates
        self.lifetime = lifetime
        self.onClose = onClose
    }

    /// Closes the underlying socket. The updates stream ends right after.
    func close() {
        onClose()
    }
}

/// The events-socket connection the session's `RealtimeEventsModel` consumes.
/// `WebSocketScanRealtimeClient` is the production WebSocket implementation;
/// tests inject a scripted stream through `WebSessionController.realtimeClient`.
nonisolated protocol ScanRealtimeStreaming: Sendable {
    /// Mints a ticket and opens a subscription for the offered channels among
    /// `ScanRealtimeFrame.requestedChannels`. Throws when the caller
    /// cannot open one (for example `403` refusing the session).
    func openScanStream(_ scope: ProfileScope) async throws -> ScanRealtimeSession
}

// MARK: - Live WebSocket implementation

/// Opens the events socket with `URLSessionWebSocketTask` and subscribes to
/// the channels it offers.
final class WebSocketScanRealtimeClient: ScanRealtimeStreaming, @unchecked Sendable {
    /// The offer, in order: the protocol then the single-use ticket.
    static let eventsProtocol = "silo.events.v2"

    let session: URLSession
    private let diagnostics: SiloDiagnostics

    init(session: URLSession? = nil, diagnostics: SiloDiagnostics = .shared) {
        self.diagnostics = diagnostics
        if let session {
            self.session = session
            return
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    /// The configured base URL with the WebSocket scheme, keeping any
    /// reverse-proxy path prefix.
    static func socketURL(baseURL: URL) -> URL? {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        switch components?.scheme?.lowercased() {
        case "https", "wss": components?.scheme = "wss"
        case "http", "ws": components?.scheme = "ws"
        default: return nil
        }
        let base = components?.path ?? ""
        let joined = base.hasSuffix("/") ? base + "api/v2/events/ws" : base + "/api/v2/events/ws"
        components?.path = joined
        return components?.url
    }

    func mintTicket(_ scope: ProfileScope) async throws -> EventsSocketTicket {
        var request = URLRequest(url: SiloRequestURL.make(entryPoint: .eventsSocketTicket, baseURL: scope.baseURL))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(scope.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(scope.profileID, forHTTPHeaderField: "X-Profile-Id")
        if let token = scope.profileToken {
            request.setValue(token, forHTTPHeaderField: "X-Profile-Token")
        }
        SiloClientIdentity.apply(to: &request)
        request.setValue(SiloClientIdentity.family, forHTTPHeaderField: "X-Silo-Client-Family")
        let response = try await diagnostics.send(
            request, session: session, context: .profile(scope), operationName: "createEventsSocketTicket"
        )
        guard (200..<300).contains(response.status) else {
            throw diagnostics.httpFailureError(for: response)
        }
        do {
            let ticket = try JSONDecoder().decode(EventsSocketTicket.self, from: response.data)
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
            return ticket
        } catch {
            response.exchange.completeDecodingFailure(
                status: response.status, body: response.data, error: error, contentType: response.contentType
            )
            throw SiloAPIError.decodingFailed(
                statusCode: response.status,
                detail: SiloDiagnosticExchange.describe(decodingError: error)
            )
        }
    }

    func openScanStream(_ scope: ProfileScope) async throws -> ScanRealtimeSession {
        let ticket = try await mintTicket(scope)
        guard ticket.protocol == Self.eventsProtocol else {
            throw SiloAPIError.malformedProblem(statusCode: 200)
        }
        guard let url = Self.socketURL(baseURL: scope.baseURL) else {
            throw SiloAPIError.malformedProblem(statusCode: 0)
        }
        let protocols = [Self.eventsProtocol, "silo.ticket.\(ticket.ticket)"]
        let task = session.webSocketTask(with: url, protocols: protocols)
        task.resume()
        return startFrameLoop(task: task, lifetime: .seconds(ticket.maxConnectionSeconds))
    }

    private func startFrameLoop(task: URLSessionWebSocketTask, lifetime: Duration) -> ScanRealtimeSession {
        let (stream, continuation) = AsyncStream<ScanRealtimeUpdate>.makeStream()
        let state = FrameLoopState(task: task, continuation: continuation)
        continuation.onTermination = { _ in
            state.close()
        }
        Task {
            await state.run()
        }
        return ScanRealtimeSession(updates: stream, lifetime: lifetime, onClose: { state.close() })
    }
}

/// `EventsSocketTicket` (`POST /api/v2/events/ws-ticket`).
nonisolated struct EventsSocketTicket: Decodable, Equatable, Sendable {
    let ticket: String
    let expiresIn: Int
    let maxConnectionSeconds: Int
    let `protocol`: String

    private enum CodingKeys: String, CodingKey {
        case ticket, `protocol`
        case expiresIn = "expires_in"
        case maxConnectionSeconds = "max_connection_seconds"
    }
}
