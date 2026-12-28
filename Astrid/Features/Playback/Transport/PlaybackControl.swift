import Foundation

/// Protocol v3 §2.5 and §6.1. The upgrade uses a one-use ticket only.
/// Neither the ticket nor the WebSocket frames enter diagnostics.
nonisolated enum PlaybackControl {
    static let name = "silo.playback-control.v2"

    static let commands = [
        "pause", "unpause", "play_pause", "stop", "terminate", "display_message",
        "server_restarting", "server_shutting_down", "plan_invalidated"
    ]

    enum State: Sendable {
        case connected
        case reconnecting
        case ended(SessionEndReason)
    }

    struct Backoff {
        private var delay = 1

        // A missing recipe can keep returning the same short Retry-After.
        // Treat it as a floor so the client still backs off during a long outage.
        mutating func next(retryAfter: String?) -> Duration {
            let requested = Int(retryAfter?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
            defer { delay = min(delay * 2, 30) }
            return .seconds(max(delay, min(requested, 60)))
        }

        mutating func afterDisconnect(closeCode: Int?, response: HTTPURLResponse?) -> Duration? {
            guard closeCode != 4002, response?.statusCode != 403, response?.statusCode != 409 else { return nil }
            // An upgrade 404 can mean the play ended after minting. A fresh
            // mint distinguishes an ended attempt (410) from an unknown one.
            return next(retryAfter: response?.value(forHTTPHeaderField: "Retry-After"))
        }
    }

    struct Ticket: Decodable {
        let ticket: String
        let `protocol`: String
    }

    struct Frame: Decodable {
        let type: String
        let session_id: String
        let name: String
        let command_id: String?
        let payload: Payload?
        let reason: String?
        /// The player state an event carries. No frame has such a member:
        /// `decode` fills it in.
        private(set) var event: PlaybackControlEvent?

        static func decode(_ data: Data) -> Frame? {
            guard var frame = try? JSONDecoder().decode(Frame.self, from: data) else { return nil }
            if frame.type == "event" { frame.event = PlaybackControlEvent(name: frame.name, frame: data) }
            return frame
        }

        var endsSession: Bool { type == "command" && (name == "stop" || name == "terminate") }

        struct Payload: Decodable {
            let plan_id: String?
            let file_id: Int?
            let message: String?
            let title: String?
        }
    }

    static func send(_ object: [String: Any], on socket: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }

    private static func socketURL(path: String, baseURL: URL) -> URL? {
        let url = SiloRequestURL.make(path: path, baseURL: baseURL)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = url.scheme == "https" ? "wss" : "ws"
        return components.url
    }

    static func run(client: PlaybackAPIClient, sessionID: String, installationID: String,
                    onState: @escaping @MainActor @Sendable (State) async -> Void,
                    handle: @escaping @MainActor @Sendable (Frame) async -> Bool) async {
        guard !sessionID.isEmpty, sessionID != ".", sessionID != "..",
              sessionID.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) }) else { return }
        let path = "/api/v2/playback/sessions/\(sessionID)/control/ws"
        guard let endpoint = socketURL(path: path, baseURL: client.baseURL) else { return }
        var backoff = Backoff()
        while !Task.isCancelled {
            var connection: URLSessionWebSocketTask?
            do {
                let request = try client.request(method: "POST", path: path + "-ticket",
                    body: ["installation_id": installationID], operationName: "createPlaybackControlSocketTicket")
                guard let (body, http) = try await mintTicket(request, session: client.session),
                      !Task.isCancelled else { return }
                if http.statusCode == 410 {
                    let failure = PlaybackAPIClient.mapFailure(status: 410, body: body)
                    await onState(.ended(failure == .sessionPausedTimeout ? .pausedTimeout : .administrator))
                    return
                }
                if http.statusCode == 503 || http.statusCode == 429 {
                    let retry = http.value(forHTTPHeaderField: "Retry-After")
                    try await Task.sleep(for: backoff.next(retryAfter: retry))
                    continue
                }
                guard (200..<300).contains(http.statusCode),
                      let proof = try? JSONDecoder().decode(Ticket.self, from: body),
                      proof.protocol == name, !proof.ticket.isEmpty, proof.ticket.utf8.count <= 4096,
                      proof.ticket.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) })
                else { return }
                let socket = client.session.webSocketTask(with: endpoint, protocols: [name, "silo.ticket." + proof.ticket])
                connection = socket
                socket.maximumMessageSize = 512 * 1024
                socket.resume()
                defer { socket.cancel(with: .goingAway, reason: nil) }
                try await receiveFrames(on: socket, sessionID: sessionID, onHello: {
                    await onState(.connected)
                }, handle: handle)
                return
            } catch {
                guard !Task.isCancelled, let delay = backoff.afterDisconnect(
                    closeCode: connection?.closeCode.rawValue,
                    response: connection?.response as? HTTPURLResponse) else { return }
                if connection != nil { await onState(.reconnecting) }
                try? await Task.sleep(for: delay)
            }
        }
    }

    /// The socket outlives the access token it was opened with, so a refused
    /// mint is repeated once with a renewed one. Only the session that sent the
    /// refused token can renew it, so a signed-out profile stays signed out.
    static func mintTicket(
        _ request: URLRequest, session: URLSession
    ) async throws -> (Data, HTTPURLResponse)? {
        let (body, response) = try await session.boundedData(for: request, maximumBytes: ResponseLimit.document)
        guard let http = response as? HTTPURLResponse else { return nil }
        guard let token = await SessionCoordinator.replacement(
            for: request, refusedWith: http.statusCode, body: body) else { return (body, http) }
        var retry = request
        retry.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (retryBody, retryResponse) = try await session.boundedData(
            for: retry, maximumBytes: ResponseLimit.document)
        return (retryResponse as? HTTPURLResponse).map { (retryBody, $0) }
    }

    private static func receiveFrames(
        on socket: URLSessionWebSocketTask, sessionID: String,
        onHello: @Sendable () async -> Void,
        handle: @escaping @MainActor @Sendable (Frame) async -> Bool
    ) async throws {
        try await withTaskCancellationHandler {
            try await send(["type": "hello", "session_id": sessionID,
                "client": ["name": "Astrid", "version": SiloClientIdentity.version],
                "capabilities": ["commands": commands]],
                on: socket)
            await onHello()
            while !Task.isCancelled {
                let data: Data
                switch try await socket.receive() {
                case .data(let bytes): data = bytes
                case .string(let text): data = Data(text.utf8)
                @unknown default: continue
                }
                guard let frame = Frame.decode(data),
                      frame.session_id == sessionID else { continue }
                if frame.type == "event" {
                    _ = await handle(frame)
                    continue
                }
                guard frame.type == "command", let id = frame.command_id, !id.isEmpty else { continue }
                if frame.name == "plan_invalidated" {
                    try await send(["type": "ack", "session_id": sessionID,
                                    "command_id": id, "status": "accepted"], on: socket)
                }
                let success = await handle(frame)
                let result = ["type": "result", "session_id": sessionID, "command_id": id,
                              "status": success ? "completed" : "rejected"]
                if success && frame.endsSession {
                    // Revocation can close the lane first. Never reconnect after teardown.
                    try? await send(result, on: socket)
                    return
                }
                try await send(result, on: socket)
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}

/// The markers or subtitle an event brings, read as the watch state and the plan
/// read theirs.
nonisolated struct PlaybackControlEvent: Decodable, Sendable {
    /// `markers_updated`: every marked stretch the file now has.
    private(set) var markers: [MarkerSpan]?
    /// `subtitle_ready`: the stored subtitle that was added.
    private(set) var subtitleID: String?
    /// Its track, when the server could place it.
    private(set) var track: SubtitleTrack?

    init(from _: any Decoder) throws {}

    init?(name: String, frame: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return nil }
        switch name {
        case "markers_updated":
            markers = MarkerSpan.all(in: payload)
        case "subtitle_ready":
            subtitleID = PlaybackContractDecoder.storedSubtitleID(payload["subtitle_id"])
            track = payload["track"].flatMap { PlaybackContractDecoder.decodeSubtitleTrack($0) }
        default:
            return nil
        }
    }
}
