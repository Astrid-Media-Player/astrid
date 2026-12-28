//
//  ScanRealtimeFrame.swift
//  Astrid
//
//  Parsing of `silo.events.v2` frames for the `scans` + `catalog` subscription.
//

import Foundation
import os

/// One parsed `silo.events.v2` frame as it affects the `scans` + `catalog` +
/// `user_state` subscription.
nonisolated enum ScanRealtimeFrame: Equatable, Sendable {
    /// The channels the subscription requests: `scans` when the connection
    /// offers it (acting administrator), `catalog` for per-item changes and
    /// `user_state` for the acting profile's watch-state changes (the
    /// documented `user_state.changed` event carries `playback_stopped` so a
    /// client refreshes Continue Watching as soon as a playback stop's writes
    /// land). A channel the connection does not offer is simply not requested
    /// (`docs/realtime-api.md`).
    static let requestedChannels = ["scans", "catalog", "user_state", "user_settings", "tv", "sessions", "jobs"]

    /// `hello`: the server offered its channels. `available` is the list.
    case hello(availableChannels: [String])
    /// `subscribed`: the subscription was acknowledged (`rejected` lists any
    /// channel the connection was not allowed).
    case subscribed(rejected: [String])
    /// `snapshot` on the `scans` channel: the active scans.
    case snapshot([ScanRunEvent])
    /// `event` on the `scans` channel: one scan run's status changed.
    case event(ScanRunEvent)
    /// `event` on the `catalog` channel: `catalog.item.changed`.
    case catalogItemChanged(CatalogItemChangedEvent)
    /// `event` on the `catalog` channel: one of `CatalogChange.scopeEvents`.
    case catalogChanged(CatalogChange)
    /// `event` on the `user_state` channel: `user_state.changed` for the
    /// acting profile (a favorite/watchlist/history/watched change, or a
    /// playback progress write; `playback_stopped` marks a stop's finalized
    /// watch-state writes).
    case userStateChanged(UserStateChangedEvent)
    /// `user_settings.changed` on the `user_settings` channel.
    case userSettingsChanged(UserSettingsChangedEvent)
    /// `download` on `user_state`: a prepared artifact became ready or failed.
    case downloadEvent(DownloadRealtimeEvent)
    /// A snapshot or event on the `tv` channel.
    case tvEvent(TVRealtimeEvent)
    /// A snapshot or event on the admin-only `sessions` or `jobs` channel.
    case adminChanged(AdminRealtimeChange)
    /// `access_changed`: the connection's authority changed; reconnect.
    case accessChanged
    /// Anything else (another channel's frame, unknown type): ignore. That
    /// includes `error`: Silo keeps the socket open when one channel's snapshot
    /// fails, and closes it itself after a fault that ends the connection.
    case ignore

    /// What an event or snapshot frame tells the model; nil for the frames
    /// that run the connection itself.
    var update: ScanRealtimeUpdate? {
        switch self {
        case .snapshot(let runs): .snapshot(runs)
        case .event(let run): .event(run)
        case .catalogItemChanged(let change): .catalogItemChanged(change)
        case .catalogChanged(let change): .catalogChanged(change)
        case .userStateChanged(let change): .userStateChanged(change)
        case .userSettingsChanged(let change): .userSettingsChanged(change)
        case .downloadEvent(let event): .downloadEvent(event)
        case .tvEvent(let event): .tvEvent(event)
        case .adminChanged(let change): .adminChanged(change)
        case .hello, .subscribed, .accessChanged, .ignore: nil
        }
    }

    /// Parses one text frame. Pure so the protocol is unit-testable without a
    /// live socket.
    static func parse(_ data: Data) -> ScanRealtimeFrame {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else {
            return .ignore
        }
        switch type {
        case "hello":
            let available = object["available_channels"] as? [String] ?? []
            return .hello(availableChannels: available)
        case "subscribed":
            let rejected = (object["rejected"] as? [[String: Any]] ?? [])
                .compactMap { $0["channel"] as? String }
            return .subscribed(rejected: rejected)
        case "snapshot":
            return parseSnapshot(object)
        case "event":
            return parseEvent(object)
        case "access_changed":
            return .accessChanged
        default:
            return .ignore
        }
    }

    private static func parseSnapshot(_ object: [String: Any]) -> ScanRealtimeFrame {
        switch object["channel"] as? String {
        case "tv":
            return .tvEvent(.snapshot(lineupRevision: lineupRevision(object)))
        case "sessions":
            return .adminChanged(.sessionsSubscribed)
        case "jobs":
            return .adminChanged(.jobsSubscribed)
        case "scans":
            return decode([ScanRunEvent].self, from: object["data"]).map(ScanRealtimeFrame.snapshot) ?? .ignore
        default:
            return .ignore
        }
    }

    private static func parseAdminEvent(_ object: [String: Any]) -> ScanRealtimeFrame {
        if object["channel"] as? String == "sessions" { return .adminChanged(.sessionsChanged) }
        guard let id = (object["data"] as? [String: Any])?["id"] as? String else { return .ignore }
        return .adminChanged(.jobChanged(id: id, isProgress: object["event"] as? String == "job.progress"))
    }

    private static func lineupRevision(_ object: [String: Any]) -> String? {
        (object["data"] as? [String: Any])?["lineup_revision"] as? String
    }

    private static func parseTVEvent(_ object: [String: Any]) -> ScanRealtimeFrame {
        switch object["event"] as? String {
        case "tv.guide_changed": .tvEvent(.guideChanged(lineupRevision: lineupRevision(object)))
        case "tv.collections_changed": .tvEvent(.collectionsChanged(lineupRevision: lineupRevision(object)))
        case "tv.session_ended":
            decode(TVSessionEndedEvent.self, from: object["data"]).map { .tvEvent(.sessionEnded($0)) } ?? .ignore
        default: .ignore
        }
    }

    private static func parseUserSettingsEvent(_ object: [String: Any]) -> ScanRealtimeFrame {
        guard object["event"] as? String == "user_settings.changed",
              let change = decode(UserSettingsChangedEvent.self, from: object["data"]) else { return .ignore }
        return .userSettingsChanged(change)
    }

    /// Parses a frame whose `type` is `event` by its `channel`.
    private static func parseEvent(_ object: [String: Any]) -> ScanRealtimeFrame {
        guard let channel = object["channel"] as? String else { return .ignore }
        if channel == "tv" { return parseTVEvent(object) }
        if channel == "user_settings" { return parseUserSettingsEvent(object) }
        if channel == "sessions" || channel == "jobs" { return parseAdminEvent(object) }
        if channel == "scans" {
            guard let run = decode(ScanRunEvent.self, from: object["data"]) else {
                return .ignore
            }
            return .event(run)
        }
        if channel == "catalog", object["event"] as? String == "catalog.item.changed",
           let change = decode(CatalogItemChangedEvent.self, from: object["data"]) {
            return .catalogItemChanged(change)
        }
        if channel == "catalog", let event = object["event"] as? String, CatalogChange.scopeEvents.contains(event) {
            // A payload that cannot be read still says the catalog changed.
            return .catalogChanged(decode(CatalogChange.self, from: object["data"]) ?? .everything)
        }
        if channel == "user_state", object["event"] as? String == "user_state.changed",
           let change = decode(UserStateChangedEvent.self, from: object["data"]) {
            return .userStateChanged(change)
        }
        if channel == "user_state", object["event"] as? String == "download",
           let event = decode(DownloadRealtimeEvent.self, from: object["data"]) {
            return .downloadEvent(event)
        }
        return .ignore
    }

        fileprivate static func decode<T: Decodable>(_ type: T.Type, from raw: Any?) -> T? {
            guard let raw, JSONSerialization.isValidJSONObject(["data": raw]),
                  let data = try? JSONSerialization.data(withJSONObject: ["data": raw]) else {
                return nil
            }
            return (try? JSONDecoder().decode(ScanRealtimeEnvelope<T>.self, from: data))?.data
        }

    /// `{ "data": … }` wrapper for decoding a frame's data member.
    private nonisolated struct ScanRealtimeEnvelope<T: Decodable>: Decodable {
        let data: T
    }

    /// The `subscribe` frame for the requested channels (filtered to those the
    /// connection offered when `available` is given).
    static func subscribeFrame(requestID: String = "req-1", channels: [String] = requestedChannels) -> String {
        let frame: [String: Any] = ["type": "subscribe", "request_id": requestID, "channels": channels]
        guard let data = try? JSONSerialization.data(withJSONObject: frame),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"type":"subscribe","request_id":"req-1","channels":["scans","catalog"]}"#
        }
        return text
    }
}

/// The receive loop for one events socket connection: subscribes on `hello`,
/// yields each event, and ends the stream with why when the socket stops.
final class FrameLoopState: @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let continuation: AsyncStream<ScanRealtimeUpdate>.Continuation
    private let lock = NSLock()
    private var closed = false
    private var pingTask: Task<Void, Never>?
    /// The channels the subscribe frame asked for, so a `subscribed` frame's
    /// `rejected` list can be judged against what was requested.
    private var subscribedChannels: [String] = ScanRealtimeFrame.requestedChannels

    init(task: URLSessionWebSocketTask, continuation: AsyncStream<ScanRealtimeUpdate>.Continuation) {
        self.task = task
        self.continuation = continuation
    }

    func close() {
        lock.lock()
        let alreadyClosed = closed
        closed = true
        let pings = pingTask
        pingTask = nil
        lock.unlock()
        if alreadyClosed { return }
        pings?.cancel()
        task.cancel(with: .goingAway, reason: nil)
        continuation.finish()
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    /// How often a quiet connection is checked, and how long a pong may take.
    /// A connection lost to sleep or a network change delivers no close, so
    /// without this it would look open until its five-minute lifetime ended.
    static let pingInterval = Duration.seconds(20)

    /// Cancels the socket, which ends the receive loop, when a ping is not
    /// answered before the next one is due.
    private func startPinging() {
        let pings = Task { [weak self] in
            let answered = OSAllocatedUnfairLock(initialState: true)
            while !Task.isCancelled {
                do { try await Task.sleep(for: Self.pingInterval) } catch { return }
                guard let self, !self.isClosed else { return }
                guard answered.withLock({ $0 }) else {
                    self.task.cancel(with: .goingAway, reason: nil)
                    return
                }
                answered.withLock { $0 = false }
                self.task.sendPing { error in
                    if error == nil { answered.withLock { $0 = true } }
                }
            }
        }
        lock.lock()
        pingTask = pings
        lock.unlock()
    }

    func run() async {
        startPinging()
        var end: ScanRealtimeEnd = .retryable
        do {
            while !Task.isCancelled && !isClosed {
                let message = try await task.receive()
                guard !isClosed else { return }
                guard let data = Self.payload(of: message) else { continue }
                if let terminal = try await handle(ScanRealtimeFrame.parse(data)) {
                    end = terminal
                    finish(end)
                    return
                }
            }
        } catch {
            // The socket closed or dropped; a close code says which.
            end = ScanRealtimeEnd(closeCode: task.closeCode.rawValue)
        }
        finish(end)
    }

    /// The bytes of a received socket message, or nil for unknown kinds.
    private static func payload(of message: URLSessionWebSocketTask.Message) -> Data? {
        switch message {
        case .string(let text): return Data(text.utf8)
        case .data(let bytes): return bytes
        @unknown default: return nil
        }
    }

    /// Applies one parsed frame. Returns the end reason when the stream must
    /// stop for a non-retryable reason.
    private func handle(_ frame: ScanRealtimeFrame) async throws -> ScanRealtimeEnd? {
        switch frame {
        case .hello(let available):
            return try await handleHello(available)
        case .subscribed(let rejected):
            // Only when the connection was refused every channel we
            // asked for does retrying make no sense.
            guard subscribedChannels.contains(where: { !rejected.contains($0) }) else { return .final }
            continuation.yield(.subscribed)
        case .accessChanged:
            // The next ticket is minted under the new access.
            return .reconnectNow
        default:
            if let update = frame.update { continuation.yield(update) }
        }
        return nil
    }

    /// Subscribes to the offered channels among those requested
    /// (`scans` is admin-only; `catalog` is available to every authenticated
    /// profile). An unlisted hello offers all.
    private func handleHello(_ available: [String]) async throws -> ScanRealtimeEnd? {
        let requested = ScanRealtimeFrame.requestedChannels
        let channels = available.isEmpty
            ? requested
            : requested.filter { available.contains($0) }
        guard !channels.isEmpty else {
            // The connection offers neither channel: nothing to do.
            return .final
        }
        subscribedChannels = channels
        try await task.send(.string(ScanRealtimeFrame.subscribeFrame(channels: channels)))
        return nil
    }

    private func finish(_ end: ScanRealtimeEnd) {
        if !isClosed {
            continuation.yield(.ended(end))
        }
        close()
    }
}
