//
//  ScanRealtimeFrame.swift
//  Astrid
//
//  Parsing of `silo.events.v2` frames for the `scans` + `catalog` subscription.
//

import Foundation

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
    static let requestedChannels = ["scans", "catalog", "user_state"]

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
    /// `event` on the `user_state` channel: `user_state.changed` for the
    /// acting profile (a favorite/watchlist/history/watched change, or a
    /// playback progress write; `playback_stopped` marks a stop's finalized
    /// watch-state writes).
    case userStateChanged(UserStateChangedEvent)
    /// `download` on `user_state`: a prepared artifact became ready or failed.
    case downloadEvent(DownloadRealtimeEvent)
    /// `access_changed`: the connection's authority changed; reconnect.
    case accessChanged
    /// `error`: the protocol reported a fault; reconnect.
    case error
    /// Anything else (another channel's frame, unknown type): ignore.
    case ignore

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
            guard object["channel"] as? String == "scans",
                  let runs = decode([ScanRunEvent].self, from: object["data"]) else {
                return .ignore
            }
            return .snapshot(runs)
        case "event":
            return parseEvent(object)
        case "access_changed":
            return .accessChanged
        case "error":
            return .error
        default:
            return .ignore
        }
    }

    /// Parses a frame whose `type` is `event` by its `channel`.
    private static func parseEvent(_ object: [String: Any]) -> ScanRealtimeFrame {
        guard let channel = object["channel"] as? String else { return .ignore }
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

/// The receive loop for one events socket connection: sends the scans
/// subscription on `hello`, yields snapshots and scan events, and ends the
/// stream with why when the socket stops.
final class FrameLoopState: @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let continuation: AsyncStream<ScanRealtimeUpdate>.Continuation
    private let lock = NSLock()
    private var closed = false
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
        lock.unlock()
        if alreadyClosed { return }
        task.cancel(with: .goingAway, reason: nil)
        continuation.finish()
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func run() async {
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
            // The socket closed or dropped. A close that revoked the credential
            // ends the next ticket mint with 401/403, so a retry is both safe
            // and self-limiting.
            end = .retryable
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
            let remaining = subscribedChannels.filter { !rejected.contains($0) }
            return remaining.isEmpty ? .final : nil
        case .snapshot(let runs):
            continuation.yield(.snapshot(runs))
        case .event(let run):
            continuation.yield(.event(run))
        case .catalogItemChanged(let change):
            continuation.yield(.catalogItemChanged(change))
        case .userStateChanged(let change):
            continuation.yield(.userStateChanged(change))
        case .downloadEvent(let event):
            continuation.yield(.downloadEvent(event))
        case .accessChanged, .error:
            // The server changes the connection authority or reports a
            // fault: reconnect (the next ticket decides if allowed).
            return .retryable
        case .ignore:
            break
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
