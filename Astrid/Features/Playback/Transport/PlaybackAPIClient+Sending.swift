//
//  PlaybackAPIClient+Sending.swift
//  Astrid
//
//  Building, sending and decoding playback requests with the shared Silo
//  diagnostics recorded for every exchange.
//

import Foundation

extension PlaybackAPIClient {
    // MARK: - Sending

    /// The raw 2xx answer, with its diagnostic exchange still open for the
    /// decoding outcome.
    struct SentResponse {
        let data: Data
        let status: Int
        let exchange: SiloDiagnosticExchange
    }

    /// Builds the documented request.
    func request(
        method: String,
        path: String,
        body: [String: Any]?,
        operationName: String
    ) throws -> URLRequest {
        let url = SiloRequestURL.make(path: path, baseURL: baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = method
        PlaybackLog.requestBuilt(
            method, path: path,
            headers: PlaybackLog.AttachedHeaders(
                hasBearer: !accessToken.isEmpty,
                profile: profileID.isEmpty ? "none" : "set",
                hasProfileToken: profileToken != nil),
            body: body)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(profileID, forHTTPHeaderField: "X-Profile-Id")
        if let profileToken {
            request.setValue(profileToken, forHTTPHeaderField: "X-Profile-Token")
        }
        // A learned bandwidth limit and the device registry are both keyed by
        // this; without it neither records nor applies anything.
        request.setValue(PlaybackDeviceIdentity.id, forHTTPHeaderField: "X-Silo-Device-Id")
        request.setValue(PlaybackDeviceIdentity.name, forHTTPHeaderField: "X-Silo-Device-Name")
        request.setValue(PlaybackDeviceIdentity.platform, forHTTPHeaderField: "X-Silo-Device-Platform")
        SiloClientIdentity.apply(to: &request)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
            } catch {
                throw diagnostics.serializationFailure(
                    method: method, url: url, context: diagnosticContext,
                    error: error, operationName: operationName
                )
            }
        }
        return request
    }

    func send(
        method: String,
        path: String,
        body: [String: Any]? = nil,
        operationName: String,
        expectsBody: Bool = true,
        isStart: Bool = false
    ) async throws -> SentResponse {
        let request = try request(method: method, path: path, body: body, operationName: operationName)
        let diagnostic: SiloDiagnosticHTTPResponse
        do {
            diagnostic = try await diagnostics.send(
                request, session: session, context: diagnosticContext, operationName: operationName
            )
        } catch let error as SiloAPIError {
            if case .network(let urlError) = error {
                PlaybackLog.transportFailure(method, path: path, error: urlError)
                throw PlaybackTransportError.network(urlError)
            }
            if case .serializationFailed = error {
                throw PlaybackTransportError.validation(message: L10n.string("Request could not be prepared."))
            }
            PlaybackLog.transportFailure(method, path: path, error: error)
            throw PlaybackTransportError.network(URLError(.unknown))
        }
        guard (200..<300).contains(diagnostic.status) else {
            // The problem's own members say what was wrong; without them a
            // refusal is undiagnosable from outside.
            let problem = try? JSONDecoder().decode(SiloProblem.self, from: diagnostic.data)
            diagnostic.exchange.completeHTTPFailure(
                status: diagnostic.status, body: diagnostic.data, problem: problem,
                contentType: diagnostic.contentType
            )
            PlaybackLog.refusal(
                method, path: path, status: diagnostic.status,
                problemType: problem?.type, detail: problem?.explanation)
            let decision = isStart || operationName == "replanPlayback"
            throw Self.mapFailure(
                status: diagnostic.status, body: diagnostic.data, isStart: isStart,
                retryAfter: decision ? diagnostic.retryAfter : nil)
        }
        if !expectsBody {
            diagnostic.exchange.complete(
                status: diagnostic.status, body: diagnostic.data, contentType: diagnostic.contentType
            )
        }
        return SentResponse(data: diagnostic.data, status: diagnostic.status, exchange: diagnostic.exchange)
    }

    /// Decodes a 2xx answer, recording the decoding failure when the body does
    /// not match the playback contract.
    func decode<T>(_ response: SentResponse, operationName: String, _ body: (Data) throws -> T) throws -> T {
        do {
            let value = try body(response.data)
            response.exchange.complete(status: response.status, body: response.data)
            return value
        } catch {
            response.exchange.completeDecodingFailure(status: response.status, body: response.data, error: error)
            throw error
        }
    }

}

extension PlaybackTransport {
    /// Retry inside the in-flight replan so the old plan keeps playing and
    /// neither the request ID nor the sampled playback position changes.
    func replanWithRetry(
        _ request: ReplanRequest,
        sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async throws -> PlaybackDecision {
        var retries = 0
        while true {
            try Task.checkCancellation()
            do {
                let decision = try await replan(request)
                try Task.checkCancellation()
                return decision
            } catch let error as PlaybackTransportError {
                guard let delay = error.decisionRetryDelay(after: retries, isStart: false) else { throw error }
                try await sleep(delay)
                retries += 1
            }
        }
    }

    /// Sends a stop, best effort. One retry with the same `stop_id` replays the
    /// identical request, and a session the server already forgot needs no
    /// retry (§2.6).
    func sendStop(_ request: StopRequest, sessionID: String) async {
        for attempt in 0..<2 {
            do {
                _ = try await stop(request, sessionID: sessionID)
                return
            } catch let error as PlaybackTransportError {
                if case .sessionGone = error { return }
                if attempt == 1 { return }
                try? await Task.sleep(for: .seconds(1))
            } catch {
                return
            }
        }
    }
}
