//
//  SiloDiagnosticsExchange.swift
//  Astrid
//
//  One captured request to Silo: its outcome, its console representation and
//  the URLSession helper every API client uses so diagnostics are recorded the
//  same way everywhere.
//

import Foundation

// MARK: - Exchange

/// What one exchange finished with.
nonisolated private struct SiloExchangeOutcome {
    let kind: SiloDiagnosticKind
    let status: Int?
    let failure: SiloDiagnosticFailure?
}

/// One in-flight request. Created by `SiloDiagnostics.begin`; completed once
/// with the exchange's outcome. Completing more than once is harmless: only
/// the first completion is recorded and logged.
nonisolated final class SiloDiagnosticExchange: @unchecked Sendable {
    private let diagnostics: SiloDiagnostics
    private let recordID: String
    private let operation: SiloDiagnosticOperation
    private let context: SiloDiagnosticContext
    private let requestInfo: SiloDiagnosticRequestInfo
    private let startedAt = Date()
    private let clockStart = ContinuousClock.now
    private let lock = NSLock()
    private var completed = false

    init(
        diagnostics: SiloDiagnostics,
        recordID: String,
        operation: SiloDiagnosticOperation,
        context: SiloDiagnosticContext,
        requestInfo: SiloDiagnosticRequestInfo
    ) {
        self.diagnostics = diagnostics
        self.recordID = recordID
        self.operation = operation
        self.context = context
        self.requestInfo = requestInfo
    }

    /// The request succeeded (2xx), and was decoded where a body was expected.
    func complete(status: Int, body: Data, contentType: String? = nil) {
        finish(SiloExchangeOutcome(kind: .success, status: status, failure: nil))
    }

    /// The server answered with a non-2xx status. `problem` is the decoded
    /// Silo problem document, when the body was one.
    func completeHTTPFailure(status: Int, body: Data, problem: SiloProblem?, contentType: String? = nil) {
        let failure = SiloDiagnosticFailure(
            kind: .httpFailure,
            httpStatus: status,
            code: problem?.code,
            problemType: problem?.type,
            title: problem?.title,
            detail: problem?.detail,
            message: problem?.explanation,
            fieldErrors: problem?.errors ?? [],
            transport: nil,
            underlyingDomain: nil,
            underlyingCode: nil
        )
        finish(SiloExchangeOutcome(kind: .httpFailure, status: status, failure: failure))
    }

    /// URLSession could not complete the exchange.
    func completeTransportFailure(_ error: Error) {
        let translated = siloAPIError(for: error)
        let urlError: URLError
        if case .network(let wrapped) = translated { urlError = wrapped } else { urlError = URLError(.unknown) }
        let nsError = error as NSError
        let isURLError = nsError.domain == NSURLErrorDomain
        let failure = SiloDiagnosticFailure(
            kind: .transportFailure,
            httpStatus: nil,
            code: "URLError \(urlError.code.rawValue) (\(Self.name(for: urlError.code)))",
            problemType: nil,
            title: nil,
            detail: urlError.localizedDescription,
            message: nil,
            fieldErrors: [],
            transport: Self.transportKind(for: urlError.code),
            underlyingDomain: isURLError ? NSURLErrorDomain : nsError.domain,
            underlyingCode: isURLError ? nsError.code : urlError.code.rawValue
        )
        finish(SiloExchangeOutcome(kind: .transportFailure, status: nil, failure: failure))
    }

    /// A 2xx answer whose body could not be decoded.
    func completeDecodingFailure(status: Int, body: Data, error: Error, contentType: String? = nil) {
        let nsError = error as NSError
        let failure = SiloDiagnosticFailure(
            kind: .decodingFailure,
            httpStatus: status,
            code: "decoding_failed",
            problemType: nil,
            title: nil,
            detail: Self.describe(decodingError: error),
            message: nil,
            fieldErrors: [],
            transport: nil,
            underlyingDomain: nsError.domain,
            underlyingCode: nsError.code
        )
        finish(SiloExchangeOutcome(kind: .decodingFailure, status: status, failure: failure))
    }

    /// A request body could not be serialized; the request was never sent.
    func completeSerializationFailure(_ error: Error) {
        let nsError = error as NSError
        let failure = SiloDiagnosticFailure(
            kind: .serializationFailure,
            httpStatus: nil,
            code: "serialization_failed",
            problemType: nil,
            title: nil,
            detail: String(describing: error),
            message: nil,
            fieldErrors: [],
            transport: nil,
            underlyingDomain: nsError.domain,
            underlyingCode: nsError.code
        )
        finish(SiloExchangeOutcome(kind: .serializationFailure, status: nil, failure: failure))
    }

    private func finish(_ outcome: SiloExchangeOutcome) {
        lock.lock()
        if completed {
            lock.unlock()
            return
        }
        completed = true
        lock.unlock()

        let elapsed = clockStart.duration(to: ContinuousClock.now)
        let seconds = elapsed.components.seconds * 1000
        let milliseconds = Int(seconds + elapsed.components.attoseconds / 1_000_000_000_000_000)
        let record = SiloDiagnosticRecord(
            id: recordID,
            operationID: operation.id,
            operation: operation.name,
            timestamp: SiloDiagnostics.timestamp(startedAt),
            durationMilliseconds: milliseconds,
            request: requestInfo,
            context: context,
            kind: outcome.kind,
            httpStatus: outcome.status,
            responseBody: nil,
            responseByteCount: nil,
            responseOmitted: true,
            failure: outcome.failure,
            artwork: nil
        )
        diagnostics.record(record)
    }

    /// Names the `URLError` code so the console line is readable.
    static func name(for code: URLError.Code) -> String {
        urlErrorNames[code] ?? "code\(code.rawValue)"
    }

    private static let urlErrorNames: [URLError.Code: String] = [
        .timedOut: "timedOut",
        .cancelled: "cancelled",
        .cannotConnectToHost: "cannotConnectToHost",
        .cannotFindHost: "cannotFindHost",
        .dnsLookupFailed: "dnsLookupFailed",
        .notConnectedToInternet: "notConnectedToInternet",
        .networkConnectionLost: "networkConnectionLost",
        .secureConnectionFailed: "secureConnectionFailed",
        .serverCertificateUntrusted: "serverCertificateUntrusted",
        .serverCertificateHasBadDate: "serverCertificateHasBadDate",
        .serverCertificateNotYetValid: "serverCertificateNotYetValid",
        .serverCertificateHasUnknownRoot: "serverCertificateHasUnknownRoot",
        .clientCertificateRejected: "clientCertificateRejected",
        .badServerResponse: "badServerResponse",
        .unsupportedURL: "unsupportedURL",
        .appTransportSecurityRequiresSecureConnection: "appTransportSecurityRequiresSecureConnection"
    ]

    private static let connectionCodes: Set<URLError.Code> = [
        .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
        .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .callIsActive
    ]

    private static let tlsCodes: Set<URLError.Code> = [
        .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
        .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected
    ]

    static func transportKind(for code: URLError.Code) -> SiloTransportFailureKind {
        if code == .timedOut { return .timeout }
        if code == .cancelled { return .cancelled }
        if connectionCodes.contains(code) { return .connection }
        if tlsCodes.contains(code) { return .tls }
        return .other
    }

    /// A short description of a decoding error that names the failing coding
    /// path, without dumping the whole payload.
    static func describe(decodingError error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return String(describing: error)
        }
        switch decodingError {
        case .keyNotFound(let key, let context):
            return "keyNotFound(\(key.stringValue)) at \(codingPath(context.codingPath)): \(context.debugDescription)"
        case .typeMismatch(let type, let context):
            return "typeMismatch(\(type)) at \(codingPath(context.codingPath)): \(context.debugDescription)"
        case .valueNotFound(let type, let context):
            return "valueNotFound(\(type)) at \(codingPath(context.codingPath)): \(context.debugDescription)"
        case .dataCorrupted(let context):
            return "dataCorrupted at \(codingPath(context.codingPath)): \(context.debugDescription)"
        @unknown default:
            return String(describing: decodingError)
        }
    }

    private static func codingPath(_ path: [CodingKey]) -> String {
        path.isEmpty ? "<root>" : path.map(\.stringValue).joined(separator: ".")
    }
}

// MARK: - Sending with diagnostics

/// The raw response of a `SiloDiagnostics.send` exchange. The exchange stays
/// open for a 2xx answer until the caller reports whether its body decoded.
nonisolated struct SiloDiagnosticHTTPResponse: Sendable {
    let data: Data
    let status: Int
    let exchange: SiloDiagnosticExchange
    let url: URL?
    let contentType: String?
    /// The response's strong validator (`ETag`), when the server sent one.
    /// Collection edits carry it back in `If-Match` (`docs/collections-api.md`).
    let etag: String?
    /// The response's `Retry-After` delay in seconds, when the server sent a
    /// numeric one (queued jobs, rate limits, busy resources).
    var retryAfter: Int? {
        retryAfterRaw.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.map { max($0, 0) }
    }
    /// The raw `Retry-After` header value.
    let retryAfterRaw: String?
    /// The `Location` header (`/api/v2/admin/jobs/{job_id}` on an accepted
    /// item metadata refresh), when the server sent one.
    let location: String?

    init(
        data: Data,
        status: Int,
        exchange: SiloDiagnosticExchange,
        url: URL?,
        contentType: String?,
        etag: String?,
        retryAfterRaw: String? = nil,
        location: String? = nil
    ) {
        self.data = data
        self.status = status
        self.exchange = exchange
        self.url = url
        self.contentType = contentType
        self.etag = etag
        self.retryAfterRaw = retryAfterRaw
        self.location = location
    }
}

nonisolated extension SiloDiagnostics {
    /// Paths can contain account and session identifiers.
    static func defaultOperationName(for request: URLRequest) -> String {
        let method = request.httpMethod ?? "GET"
        return method
    }

    /// Records the start of a request and returns its exchange.
    func begin(
        request: URLRequest,
        operation: SiloDiagnosticOperation?,
        context: SiloDiagnosticContext,
        operationName: String? = nil
    ) -> SiloDiagnosticExchange {
        let resolved = SiloDiagnosticOperation.resolve(
            operation,
            default: operationName ?? Self.defaultOperationName(for: request)
        )
        let info = SiloDiagnosticRequestInfo.metadata(method: request.httpMethod ?? "GET")
        let id = "req-" + UUID().uuidString.prefix(8).lowercased()
        return SiloDiagnosticExchange(
            diagnostics: self,
            recordID: id,
            operation: resolved,
            context: context,
            requestInfo: info
        )
    }

    /// Performs the URLSession exchange and records it. Transport failures are
    /// recorded and thrown as `SiloAPIError.network`; an HTTP answer is
    /// returned with its exchange still open so the caller can record a
    /// decoding failure, a successful decode or an HTTP failure. Redirects are
    /// refused, and a body over `maximumBytes` is a transport failure.
    func send(
        _ request: URLRequest,
        session: URLSession,
        context: SiloDiagnosticContext,
        operationName: String? = nil,
        maximumBytes: Int = ResponseLimit.document
    ) async throws -> SiloDiagnosticHTTPResponse {
        let response = try await exchangeOnce(request, session, context, operationName, maximumBytes)
        reportVerificationRefusal(response, to: request)
        guard response.status == 401, operationName != "getCurrentUser",
              request.httpBodyStream == nil, !Task.isCancelled,
              let problem = try? JSONDecoder().decode(SiloProblem.self, from: response.data),
              ["token_refresh_required", "session_expired", "authentication_required"].contains(problem.code),
              let replacement = await SessionCoordinator.replacement(for: request) else { return response }
        completeHTTPFailure(response)
        var retry = request
        retry.setValue("Bearer \(replacement)", forHTTPHeaderField: "Authorization")
        let retried = try await exchangeOnce(retry, session, context, operationName, maximumBytes)
        reportVerificationRefusal(retried, to: retry)
        return retried
    }

    /// Every profile-scoped request passes through here, so no feature has to
    /// recognise a locked profile itself. The caller still sees the refusal.
    private func reportVerificationRefusal(_ response: SiloDiagnosticHTTPResponse, to request: URLRequest) {
        guard let refusal = ProfileVerificationRefusal(
            request: request, status: response.status, body: response.data) else { return }
        NotificationCenter.default.post(name: .astridProfileVerificationRefused, object: refusal)
    }

    private func exchangeOnce(
        _ request: URLRequest, _ session: URLSession,
        _ context: SiloDiagnosticContext, _ operationName: String?, _ maximumBytes: Int
    ) async throws -> SiloDiagnosticHTTPResponse {
        let exchange = begin(request: request, operation: nil, context: context, operationName: operationName)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.boundedData(for: request, maximumBytes: maximumBytes)
        } catch {
            exchange.completeTransportFailure(error)
            throw siloAPIError(for: error)
        }
        guard let http = response as? HTTPURLResponse else {
            exchange.completeTransportFailure(URLError(.badServerResponse))
            throw SiloAPIError.network(URLError(.badServerResponse))
        }
        return SiloDiagnosticHTTPResponse(
            data: data,
            status: http.statusCode,
            exchange: exchange,
            url: http.url,
            contentType: http.value(forHTTPHeaderField: "Content-Type"),
            etag: http.value(forHTTPHeaderField: "ETag"),
            retryAfterRaw: http.value(forHTTPHeaderField: "Retry-After"),
            location: http.value(forHTTPHeaderField: "Location")
        )
    }

    /// Records a non-2xx answer as an HTTP failure and returns the decoded Silo
    /// problem when the body was one.
    @discardableResult
    func completeHTTPFailure(_ response: SiloDiagnosticHTTPResponse) -> SiloProblem? {
        let problem = try? JSONDecoder().decode(SiloProblem.self, from: response.data)
        response.exchange.completeHTTPFailure(
            status: response.status,
            body: response.data,
            problem: problem,
            contentType: response.contentType
        )
        return problem
    }

    /// Turns a non-2xx response into the `SiloAPIError` every client throws,
    /// recording the HTTP failure first.
    func httpFailureError(for response: SiloDiagnosticHTTPResponse) -> SiloAPIError {
        if let problem = completeHTTPFailure(response), problem.status == response.status {
            return .problem(problem)
        }
        return .malformedProblem(statusCode: response.status)
    }

    /// Records a request whose body could not be encoded, and returns the error
    /// the client throws. Nothing was sent.
    func serializationFailure(
        method: String,
        url: URL,
        operation: SiloDiagnosticOperation? = nil,
        context: SiloDiagnosticContext,
        error: Error,
        operationName: String? = nil
    ) -> SiloAPIError {
        let resolved = SiloDiagnosticOperation.resolve(
            operation,
            default: operationName ?? method
        )
        let info = SiloDiagnosticRequestInfo.metadata(method: method)
        let id = "req-" + UUID().uuidString.prefix(8).lowercased()
        let exchange = SiloDiagnosticExchange(
            diagnostics: self,
            recordID: id,
            operation: resolved,
            context: context,
            requestInfo: info
        )
        exchange.completeSerializationFailure(error)
        return .serializationFailed(SiloDiagnosticExchange.describe(decodingError: error))
    }

    /// Encodes a request body, recording a serialization failure instead of
    /// letting a bare `EncodingError` escape unobserved.
    func encodeBody<Body: Encodable>(
        _ body: Body,
        method: String,
        url: URL,
        operation: SiloDiagnosticOperation? = nil,
        context: SiloDiagnosticContext,
        operationName: String? = nil
    ) throws -> Data {
        do {
            return try JSONEncoder().encode(body)
        } catch {
            throw serializationFailure(
                method: method,
                url: url,
                operation: operation,
                context: context,
                error: error,
                operationName: operationName
            )
        }
    }
}
