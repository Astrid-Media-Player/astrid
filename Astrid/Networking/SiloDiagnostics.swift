//
//  SiloDiagnostics.swift
//  Astrid
//
//  Centralised diagnostics for every request Astrid makes to Silo Server.
//
//  Only metadata survives capture. Payloads and server-provided text can
//  contain credentials or identifying information under arbitrary keys.

import Foundation
import OSLog

// MARK: - Operation / correlation

/// Identifies one logical operation (for example removing a Continue Watching
/// card, which is a mutation followed by a refresh). Every request made while
/// an operation is bound to the task shares its `id`, so the console and the
/// copied report show related requests together.
nonisolated struct SiloDiagnosticOperation: Equatable, Sendable {
    let id: String
    let name: String

    init(id: String = SiloDiagnosticOperation.newID(), name: String) {
        self.id = id
        self.name = name
    }

    static func newID() -> String {
        "op-" + UUID().uuidString.prefix(8).lowercased()
    }

    /// The explicit operation, else the task's current operation (so requests
    /// in one `withOperation` block share its correlation id), else a fresh
    /// operation named `name`.
    static func resolve(_ explicit: SiloDiagnosticOperation?, default name: String) -> SiloDiagnosticOperation {
        if let explicit { return explicit }
        if let current = SiloDiagnostics.currentOperation { return current }
        return SiloDiagnosticOperation(name: name)
    }
}

// MARK: - Server / profile context

/// Who and where a request was sent as, without credentials.
nonisolated struct SiloDiagnosticContext: Codable, Equatable, Sendable {
    /// The configured server origin and reverse-proxy prefix, no credentials.
    let server: String
    /// The acting household profile, when the request carries one.
    let profileID: String?
    /// Whether an `Authorization: Bearer` header was attached. Never the token.
    let hasAccessToken: Bool
    /// Whether an `X-Profile-Token` header was attached. Never the token.
    let hasProfileToken: Bool
    /// Which Astrid client sent the request (for example `api`, `playback`).
    let client: String

    init(
        baseURL: URL,
        profileID: String? = nil,
        hasAccessToken: Bool = false,
        hasProfileToken: Bool = false,
        client: String = "api"
    ) {
        server = SiloDiagnosticContext.describe(baseURL: baseURL)
        self.profileID = profileID
        self.hasAccessToken = hasAccessToken
        self.hasProfileToken = hasProfileToken
        self.client = client
    }

    init(server: String, profileID: String?, hasAccessToken: Bool, hasProfileToken: Bool, client: String) {
        self.server = server
        self.profileID = profileID
        self.hasAccessToken = hasAccessToken
        self.hasProfileToken = hasProfileToken
        self.client = client
    }

    /// A request sent before a session exists (discovery, sign-in).
    static func publicRequest(baseURL: URL, client: String = "api") -> SiloDiagnosticContext {
        SiloDiagnosticContext(baseURL: baseURL, client: client)
    }

    /// A request scoped to a profile: bearer token and `X-Profile-Id`, and a
    /// profile token when the profile is PIN-locked.
    static func profile(_ scope: ProfileScope, client: String = "api") -> SiloDiagnosticContext {
        SiloDiagnosticContext(
            baseURL: scope.baseURL,
            profileID: scope.profileID,
            hasAccessToken: !scope.accessToken.isEmpty,
            hasProfileToken: scope.profileToken != nil,
            client: client
        )
    }

    /// An account-scoped request with a bearer token but no acting profile.
    static func account(baseURL: URL, hasAccessToken: Bool = true, client: String = "api") -> SiloDiagnosticContext {
        SiloDiagnosticContext(baseURL: baseURL, hasAccessToken: hasAccessToken, client: client)
    }

    /// The server without any user information in the URL.
    static func describe(baseURL: URL) -> String {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.user = nil
        components?.password = nil
        components?.query = nil
        components?.fragment = nil
        return components?.string ?? baseURL.absoluteString
    }
}

// MARK: - Record

/// What kind of exchange outcome a record describes.
nonisolated enum SiloDiagnosticKind: String, Codable, Sendable {
    /// 2xx and (where a body is expected) decoded.
    case success
    /// The server answered with a non-2xx status (with or without a Silo problem document).
    case httpFailure = "http_failure"
    /// URLSession could not complete the exchange (timeout, connection, TLS, cancellation).
    case transportFailure = "transport_failure"
    /// A 2xx answer whose body could not be decoded.
    case decodingFailure = "decoding_failure"
    /// The request body could not be serialized; nothing was sent.
    case serializationFailure = "serialization_failure"
    /// An artwork reference could not be resolved into a safe request URL;
    /// nothing was sent.
    case resolutionFailure = "resolution_failure"
}

/// Transport failures told apart by what can be done about them.
nonisolated enum SiloTransportFailureKind: String, Codable, Sendable {
    case timeout
    case connection
    case cancelled
    case tls
    case other
}

/// The structured failure detail carried by a failed record.
nonisolated struct SiloDiagnosticFailure: Codable, Equatable, Sendable {
    let kind: SiloDiagnosticKind
    /// HTTP status when the server answered.
    let httpStatus: Int?
    /// Silo's stable problem identifier (last segment of `type`), or the
    /// `URLError` code for a transport failure.
    let code: String?
    /// Silo's problem type URI, when the answer was a problem document.
    let problemType: String?
    let title: String?
    /// The server's detail, or the localized description of a transport or
    /// decoding error.
    let detail: String?
    /// The server's actionable reason (`SiloProblem.explanation`): field
    /// errors when there are any, otherwise `detail`.
    let message: String?
    /// Field-level validation reasons, verbatim.
    let fieldErrors: [ProblemError]
    let transport: SiloTransportFailureKind?
    /// The underlying error domain and code for non-HTTP failures.
    let underlyingDomain: String?
    let underlyingCode: Int?
}

/// One captured request to Silo Server.
nonisolated struct SiloDiagnosticRequestInfo: Codable, Equatable, Sendable {
    let method: String
    /// The endpoint as sent: scheme, host, port, reverse-proxy prefix, path.
    /// Credential headers and URL user info are never present.
    let url: String
    let path: String
    /// Query parameters, with token-like values redacted.
    let queryParameters: [String: String]?
    /// Request headers with credential values redacted.
    let headers: [String: String]
    /// The JSON (or text) body, redacted and truncated; a multipart body is
    /// described by its size, never dumped.
    let body: String?
    let bodyByteCount: Int?
    let omittedBody: Bool
}

/// Artwork-specific metadata recorded beside an image fetch or cache answer.
///
/// URLs are already redacted when this value is built: query parameters that
/// carry signatures, credentials or tokens are replaced by
/// `SiloRedactor.placeholder`, and URL user info is removed. The media
/// identifier is the catalogue `content_id` (or profile id for an avatar),
/// never a credential.
nonisolated struct SiloDiagnosticArtwork: Codable, Equatable, Sendable {
    /// `poster`, `backdrop`, `logo`, `still`, `photo`, `profilePhoto`,
    /// `presetAvatar`, `pluginAsset`, `collectionPoster`, `libraryPoster`,
    /// `adminPoster` or `unknown`.
    let kind: String
    let mediaID: String?
    /// The URL as the API supplied it, with sensitive query values redacted.
    let originalURL: String?
    /// The absolute URL actually requested, with sensitive query values redacted.
    let resolvedURL: String?
    /// The acting server's origin and path prefix, without credentials.
    let serverOrigin: String?
    /// `memory_hit`, `disk_hit` or `miss` for a successful lookup; nil before
    /// a cache answer is known.
    let cache: String?
    /// Whether an HTTP request was dispatched to the network.
    let dispatched: Bool
    /// Whether the lookup completed (from cache, network, or a failure).
    let completed: Bool
    /// Redirect targets, each with sensitive query values redacted.
    let redirects: [String]?
    /// The response's MIME type, when one arrived.
    let mimeType: String?
    /// The response or cached image's byte count.
    let byteCount: Int?
    /// A safe, non-secret error summary (`invalid_url`, `http_404`,
    /// `decoding_failed`, `cancelled`, …).
    let error: String?
}

/// The full diagnostic record for one exchange.
nonisolated struct SiloDiagnosticRecord: Codable, Equatable, Identifiable, Sendable {
    /// The request's own correlation id.
    let id: String
    /// The logical operation this request belongs to.
    let operationID: String
    let operation: String
    let timestamp: String
    let durationMilliseconds: Int
    let request: SiloDiagnosticRequestInfo
    let context: SiloDiagnosticContext
    let kind: SiloDiagnosticKind
    let httpStatus: Int?
    /// The response body, redacted and truncated.
    let responseBody: String?
    let responseByteCount: Int?
    let responseOmitted: Bool
    let failure: SiloDiagnosticFailure?
    /// Artwork delivery metadata for an image fetch or cache answer. Absent on
    /// ordinary Silo API records, preserving the existing report shape.
    let artwork: SiloDiagnosticArtwork?

    var isFailure: Bool { kind != .success }
}

/// The top-level document copied for a bug report.
nonisolated struct SiloDiagnosticReport: Codable, Equatable, Sendable {
    let schema: String
    let generatedAt: String
    let appVersion: String
    let appBuild: String
    let records: [SiloDiagnosticRecord]

    static let schemaVersion = "astrid.api-diagnostics.v1"
}

// MARK: - Recorder

/// Stores recent exchanges and writes them to the unified log.
///
/// Thread-safe: requests complete on URLSession's threads, not the main actor.
nonisolated final class SiloDiagnostics: @unchecked Sendable {
    static let shared = SiloDiagnostics()

    /// The logical operation bound to the current task, if any.
    @TaskLocal static var currentOperation: SiloDiagnosticOperation?

    /// Binds `name` as the operation (and correlation id) for every request made
    /// inside `body`, so related requests share an operation id.
    @discardableResult
    static func withOperation<T: Sendable>(
        _ name: String,
        id: String = SiloDiagnosticOperation.newID(),
        _ body: () async throws -> T
    ) async rethrows -> T {
        try await $currentOperation.withValue(SiloDiagnosticOperation(id: id, name: name)) {
            try await body()
        }
    }

    private let lock = NSLock()
    private var storage: [SiloDiagnosticRecord] = []
    private let maximumEntries: Int
    private let logger = Logger(subsystem: "lewislarsen.Astrid", category: "api")

    /// How much of a body is kept in the structured record.
    static let maximumStoredBodyCharacters = 24_000
    /// How much of a body is written to one console line.
    static let maximumLoggedBodyCharacters = 2_400

    init(maximumEntries: Int = 250) {
        self.maximumEntries = max(1, maximumEntries)
    }

    // MARK: Recording

    func record(_ exchange: SiloDiagnosticRecord) {
        let record = exchange.metadataOnly
        lock.lock()
        storage.append(record)
        if storage.count > maximumEntries {
            storage.removeFirst(storage.count - maximumEntries)
        }
        lock.unlock()
        log(record)
    }

    /// The recent records, oldest first.
    func snapshot() -> [SiloDiagnosticRecord] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func clear() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }

    /// A structured, pretty-printed JSON report that can be pasted into a bug
    /// report. The same fields are logged for every request.
    func copyableReport() -> String {
        let report = SiloDiagnosticReport(
            schema: SiloDiagnosticReport.schemaVersion,
            generatedAt: Self.timestamp(Date()),
            appVersion: SiloClientIdentity.version,
            appBuild: SiloClientIdentity.build,
            records: snapshot()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "{\"schema\":\"\(SiloDiagnosticReport.schemaVersion)\",\"records\":[]}"
    }

    /// A human-readable report of the recent records, for the console or a
    /// pasted bug report.
    func textReport() -> String {
        snapshot().map(Self.describe).joined(separator: "\n\n")
    }

    // MARK: Console

    /// One headline plus the detail lines for every exchange, readable in
    /// Xcode's console. Credentials are already redacted.
    private func log(_ record: SiloDiagnosticRecord) {
        let message = Self.consoleMessage(record)
        if record.isFailure {
            logger.error("\(message, privacy: .public)")
        } else {
            logger.debug("\(message, privacy: .public)")
        }
    }

    /// The readable description of a record: headline, request, context,
    /// response and failure details.
    static func describe(_ record: SiloDiagnosticRecord) -> String {
        var lines: [String] = [headline(record)]
        lines.append("  context: \(contextLine(record.context))")
        lines.append(contentsOf: requestLines(record.request))
        if let body = record.responseBody {
            let logged = loggedBody(body, omitted: record.responseOmitted, bytes: record.responseByteCount)
            lines.append("  response body: \(logged)")
        }
        if let failure = record.failure {
            lines.append(contentsOf: failureLines(failure))
        }
        if let artwork = record.artwork {
            lines.append(contentsOf: artworkLines(artwork))
        }
        return lines.joined(separator: "\n")
    }

    private static func artworkLines(_ artwork: SiloDiagnosticArtwork) -> [String] {
        var bits = ["kind=\(artwork.kind)"]
        if let mediaID = artwork.mediaID { bits.append("media=\(mediaID)") }
        if let server = artwork.serverOrigin { bits.append("server=\(server)") }
        if let cache = artwork.cache { bits.append("cache=\(cache)") }
        bits.append("dispatched=\(artwork.dispatched ? "yes" : "no")")
        bits.append("completed=\(artwork.completed ? "yes" : "no")")
        var lines = ["  artwork: \(bits.joined(separator: " "))"]
        if let original = artwork.originalURL { lines.append("  artwork original URL: \(original)") }
        if let resolved = artwork.resolvedURL { lines.append("  artwork resolved URL: \(resolved)") }
        if let mime = artwork.mimeType { lines.append("  artwork MIME type: \(mime)") }
        if let bytes = artwork.byteCount { lines.append("  artwork bytes: \(bytes)") }
        if let redirects = artwork.redirects, !redirects.isEmpty {
            lines.append("  artwork redirects: \(redirects.joined(separator: " -> "))")
        }
        if let error = artwork.error { lines.append("  artwork error: \(error)") }
        return lines
    }

    private static func headline(_ record: SiloDiagnosticRecord) -> String {
        let status = record.httpStatus.map { "HTTP \($0)" } ?? "no HTTP status"
        let summary: String
        switch record.kind {
        case .success: summary = "\(status) OK"
        case .httpFailure: summary = "\(status) FAILED"
        case .transportFailure: summary = "TRANSPORT FAILURE"
        case .decodingFailure: summary = "\(status) DECODING FAILURE"
        case .serializationFailure: summary = "SERIALIZATION FAILURE"
        case .resolutionFailure: summary = "URL RESOLUTION FAILURE"
        }
        let prefix = "[\(record.id) \(record.operationID) \(record.operation)]"
        let request = "\(record.request.method) \(record.request.url)"
        return "\(prefix) \(request) -> \(summary) in \(record.durationMilliseconds) ms"
    }

    private static func contextLine(_ context: SiloDiagnosticContext) -> String {
        var bits = ["server=\(context.server)"]
        if let profileID = context.profileID { bits.append("profile=\(profileID)") }
        bits.append("bearer=\(context.hasAccessToken ? "yes" : "no")")
        bits.append("profileToken=\(context.hasProfileToken ? "yes" : "no")")
        bits.append("client=\(context.client)")
        return bits.joined(separator: " ")
    }

    private static func requestLines(_ request: SiloDiagnosticRequestInfo) -> [String] {
        var lines: [String] = []
        if let query = request.queryParameters, !query.isEmpty {
            let sorted = query.sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: "&")
            lines.append("  query: \(sorted)")
        }
        let headers = request.headers.sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: " | ")
        if !headers.isEmpty {
            lines.append("  request headers: \(headers)")
        }
        if let body = request.body {
            let logged = loggedBody(body, omitted: request.omittedBody, bytes: request.bodyByteCount)
            lines.append("  request body: \(logged)")
        }
        return lines
    }

    private static func failureLines(_ failure: SiloDiagnosticFailure) -> [String] {
        var lines: [String] = []
        var bits = ["failure=\(failure.kind.rawValue)"]
        if let status = failure.httpStatus { bits.append("status=\(status)") }
        if let code = failure.code { bits.append("code=\(code)") }
        if let transport = failure.transport { bits.append("transport=\(transport.rawValue)") }
        if let domain = failure.underlyingDomain, let underlying = failure.underlyingCode {
            bits.append("underlying=\(domain)(\(underlying))")
        }
        lines.append("  \(bits.joined(separator: " "))")
        if let type = failure.problemType { lines.append("  problem type: \(type)") }
        if let title = failure.title { lines.append("  problem title: \(title)") }
        if let detail = failure.detail { lines.append("  problem detail: \(detail)") }
        if let message = failure.message, message != failure.detail {
            lines.append("  message: \(message)")
        }
        for field in failure.fieldErrors {
            lines.append("  field error: \(field.location) [\(field.code)] \(field.detail)")
        }
        return lines
    }

    private static func loggedBody(_ body: String, omitted: Bool, bytes: Int?) -> String {
        if omitted, let bytes {
            return "<\(bytes) bytes omitted>"
        }
        if body.count > maximumLoggedBodyCharacters {
            let prefix = String(body.prefix(maximumLoggedBodyCharacters))
            return prefix + "… (\(body.count) characters; truncated — see copied report)"
        }
        return body
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

private extension SiloDiagnosticRecord {
    nonisolated var metadataOnly: Self {
        let omitted = SiloRedactor.placeholder
        return Self(
            id: id, operationID: operationID, operation: operation, timestamp: timestamp,
            durationMilliseconds: durationMilliseconds,
            request: .metadata(method: request.method),
            context: .init(server: omitted, profileID: nil, hasAccessToken: context.hasAccessToken,
                           hasProfileToken: context.hasProfileToken, client: context.client),
            kind: kind, httpStatus: httpStatus, responseBody: nil, responseByteCount: nil, responseOmitted: true,
            failure: failure.map {
                .init(kind: $0.kind, httpStatus: $0.httpStatus, code: nil, problemType: nil, title: nil,
                      detail: nil, message: nil, fieldErrors: [], transport: $0.transport,
                      underlyingDomain: nil, underlyingCode: $0.underlyingCode)
            },
            artwork: artwork
        )
    }
}
