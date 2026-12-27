import Foundation

/// Protocol v3 §2.5 and §6.1. The upgrade uses a one-use ticket only.
/// Neither the ticket nor the WebSocket frames enter diagnostics.
nonisolated enum PlaybackControl {
    static let name = "silo.playback-control.v2"

    static let commands = [
        "pause", "unpause", "play_pause", "stop", "terminate", "display_message",
        "server_restarting", "server_shutting_down", "plan_invalidated"
    ]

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

    static func run(client: PlaybackAPIClient, sessionID: String, installationID: String,
                    onSessionEnded: @escaping @MainActor @Sendable (SessionEndReason) async -> Void,
                    handle: @escaping @MainActor @Sendable (Frame) async -> Bool) async {
        guard !sessionID.isEmpty, sessionID != ".", sessionID != "..",
              sessionID.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) }) else { return }
        let path = "/api/v2/playback/sessions/\(sessionID)/control/ws"
        let url = SiloRequestURL.make(path: path, baseURL: client.baseURL)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        components.scheme = url.scheme == "https" ? "wss" : "ws"
        guard let endpoint = components.url else { return }
        var delay = 1
        while !Task.isCancelled {
            var connection: URLSessionWebSocketTask?
            do {
                let request = try client.request(method: "POST", path: path + "-ticket",
                    body: ["installation_id": installationID], operationName: "createPlaybackControlSocketTicket")
                let (body, response) = try await client.session.boundedData(
                    for: request, maximumBytes: ResponseLimit.document)
                guard let http = response as? HTTPURLResponse else { return }
                if http.statusCode == 410 {
                    let failure = PlaybackAPIClient.mapFailure(status: 410, body: body)
                    await onSessionEnded(failure == .sessionPausedTimeout ? .pausedTimeout : .administrator)
                    return
                }
                if http.statusCode == 503 || http.statusCode == 429 {
                    let retry = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? delay
                    try await Task.sleep(for: .seconds(max(1, min(retry, 300))))
                    delay = min(30, delay * 2)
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
                try await receiveFrames(on: socket, sessionID: sessionID, handle: handle)
                return
            } catch {
                if Task.isCancelled || connection?.closeCode.rawValue == 4002 { return }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 30)
            }
        }
    }

    private static func receiveFrames(
        on socket: URLSessionWebSocketTask, sessionID: String,
        handle: @escaping @MainActor @Sendable (Frame) async -> Bool
    ) async throws {
        try await withTaskCancellationHandler {
            try await send(["type": "hello", "session_id": sessionID,
                "client": ["name": "Astrid", "version": SiloClientIdentity.version],
                "capabilities": ["commands": commands]],
                on: socket)
            while !Task.isCancelled {
                let data: Data
                switch try await socket.receive() {
                case .data(let bytes): data = bytes
                case .string(let text): data = Data(text.utf8)
                @unknown default: continue
                }
                guard let frame = try? JSONDecoder().decode(Frame.self, from: data),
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
