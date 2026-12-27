//
//  SiloAPIClient.swift
//  Astrid
//

import Foundation
import OSLog

/// The public discovery answers Astrid relies on. Keeping them in a protocol
/// lets the connection logic be tested without a server.
///
/// No conformance is global-actor isolated, so the network work stays off the
/// main actor while the view model stays on it.
protocol SiloProbing: Sendable {
    /// Whether the server at `baseURL` serves the native API v2 contract.
    func checkAPICompatibility(baseURL: URL) async throws -> APISupport
    /// Whether the server still needs its first administrator account.
    func fetchSetupStatus(baseURL: URL) async throws -> Bool
    /// The deployment's stable identity. Self-asserted; it authorizes nothing.
    func fetchServerIdentity(baseURL: URL) async throws -> String
}

/// The public Silo operations, over URLSession.
///
/// Redirects are deliberately not followed: credentials must only ever be sent
/// to the address the person configured, so a connection that redirects is
/// refused instead of silently following it elsewhere.
///
/// Requests run on a session that is created per client and finished when the
/// client goes away. A session left to deinitialise keeps its connections
/// open, and the network stack then logs about asking metadata of a connection
/// it has already torn down.
final class SiloAPIClient: SiloProbing, @unchecked Sendable {
    private let session: URLSession
    private let diagnostics: SiloDiagnostics

    init(
        timeoutSeconds: TimeInterval = 15,
        diagnostics: SiloDiagnostics = .shared,
        configuration: URLSessionConfiguration = .ephemeral
    ) {
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds * 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // A person's spelling mistake should not search their local network.
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
        self.diagnostics = diagnostics
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    /// Stops all outstanding requests and releases their connections. Safe to
    /// call more than once; the client is unusable afterwards.
    nonisolated func invalidate() {
        session.invalidateAndCancel()
    }

    func checkAPICompatibility(baseURL: URL) async throws -> APISupport {
        let body = try await document(for: .systemInfo, baseURL: baseURL)
        guard let object = body as? [String: Any] else {
            throw SiloAPIError.undecodableResponse(.systemInfo)
        }
        let major = Int(Self.text(of: object["api_major"]))
        let version = object["server_version"] as? String
        if let major {
            ServerDiagnosticStore.shared.record(apiMajor: major, serverVersion: version)
            return major == 2 ? .supported : .unsupportedAPI(major: major)
        }
        if let version {
            ServerDiagnosticStore.shared.record(apiMajor: nil, serverVersion: version)
        }
        throw SiloAPIError.undecodableResponse(.systemInfo)
    }

    func fetchSetupStatus(baseURL: URL) async throws -> Bool {
        let body = try await document(for: .setupStatus, baseURL: baseURL)
        guard let object = body as? [String: Any], let needsSetup = Self.boolean(object["needs_setup"]) else {
            Self.logger.debug(
                "\(SiloAPIEntryPoint.setupStatus.path, privacy: .public) has no boolean needs_setup")
            throw SiloAPIError.undecodableResponse(.setupStatus)
        }
        return needsSetup
    }

    func fetchServerIdentity(baseURL: URL) async throws -> String {
        let body = try await document(for: .serverIdentity, baseURL: baseURL)
        guard let object = body as? [String: Any], let serverID = object["server_id"] as? String,
              !serverID.isEmpty else {
            Self.logger.debug(
                "\(SiloAPIEntryPoint.serverIdentity.path, privacy: .public) has no server_id")
            throw SiloAPIError.undecodableResponse(.serverIdentity)
        }
        return serverID
    }

    /// The name the server's owner gave it.
    func fetchServerName(baseURL: URL) async throws -> String {
        let body = try await document(for: .themeBranding, baseURL: baseURL)
        guard let object = body as? [String: Any], let name = object["server_name"] as? String else {
            throw SiloAPIError.undecodableResponse(.themeBranding)
        }
        return name
    }

    /// Fetches one documented operation and returns its decoded JSON body.
    ///
    /// Every exchange is recorded in `SiloDiagnostics` with its status, body,
    /// duration and failure class; the body is never written to the old
    /// connection log.
    private func document(for entryPoint: SiloAPIEntryPoint, baseURL: URL) async throws -> Any {
        let url = SiloRequestURL.make(entryPoint: entryPoint, baseURL: baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        SiloClientIdentity.apply(to: &request)

        let response = try await diagnostics.send(
            request,
            session: session,
            context: .publicRequest(baseURL: baseURL),
            operationName: entryPoint.diagnosticOperationName
        )

        switch response.status {
        case 200..<300:
            do {
                let object = try JSONSerialization.jsonObject(with: response.data)
                response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
                return object
            } catch {
                response.exchange.completeDecodingFailure(
                    status: response.status,
                    body: response.data,
                    error: error,
                    contentType: response.contentType
                )
                throw SiloAPIError.undecodableResponse(entryPoint)
            }
        case 400..<600:
            throw diagnostics.httpFailureError(for: response)
        default:
            throw diagnostics.httpFailureError(for: response)
        }
    }

    /// A failure as one log line: the URL error code is what the connection
    /// screen acts on, so it leads.
    static func describe(_ failure: SiloAPIError) -> String {
        switch failure {
        case .network(let error):
            return "network error \(error.code.rawValue)"
        case .problem(let problem):
            return "problem \(problem.code)"
        case .malformedProblem(let statusCode):
            return "malformed problem, HTTP \(statusCode)"
        case .undecodableResponse:
            return "undecodable response"
        case .decodingFailed(let statusCode, _):
            return "decoding failed, HTTP \(statusCode)"
        case .serializationFailed:
            return "serialization failed"
        }
    }

    /// A JSON boolean, recognised by how `JSONSerialization` bridges it.
    ///
    /// `true` and `false` are the `kCFBooleanTrue`/`kCFBooleanFalse` singletons.
    /// Their `stringValue` is `"1"` and `"0"` — not the JSON spelling — so a
    /// boolean must never be read through it. Numbers bridge to `NSNumber`
    /// subclasses that are not those singletons, so they are rejected here.
    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// A scalar member as text: numbers and booleans in their JSON spelling,
    /// strings unchanged, anything else empty.
    private static func text(of value: Any?) -> String {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    /// Addresses and error codes only: no body, header or credential is logged.
    static let logger = Logger(subsystem: "lewislarsen.Astrid", category: "connection")
}

nonisolated enum SiloRequestURL {
    /// Appends the operation's path to the saved base URL, keeping any
    /// reverse-proxy path prefix (`https://example.com/silo` + `/api/v2/...`).
    static func make(entryPoint: SiloAPIEntryPoint, baseURL: URL) -> URL {
        make(path: entryPoint.path, baseURL: baseURL)
    }

    /// Appends a server-provided path (one that starts with `/`, such as a
    /// provider's `native_start_path`) to the saved base URL, keeping any
    /// reverse-proxy path prefix.
    static func make(path: String, baseURL: URL) -> URL {
        let base = baseURL.absoluteString
        let path = base.hasSuffix("/") ? base + String(path.dropFirst()) : base + path
        // A validated base URL and a documented relative path always compose;
        // the base URL is the safe value to keep if they ever did not.
        return URL(string: path) ?? baseURL
    }
}

/// Refuses redirects so a request never leaves the address it was configured with.
/// Shared by every client in the app, so the rule has one definition.
final class RedirectRefusal: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Who Astrid says it is to the server, in the headers the Silo contract
/// declares for the purpose. None of them carries personal data.
///
/// The server records the client on every authenticated request, and its admin
/// surfaces group playback by client name, platform and version. Sending the
/// name alone left Astrid with no platform and no user agent of its own, so a
/// server could not tell an Astrid session from an unidentified one. Every
/// client sets these through `apply(to:)` rather than by hand, so a request
/// cannot reach the server half-identified.
nonisolated enum SiloClientIdentity {
    /// `X-Silo-Client`: the app's name. This is what the server groups by.
    static let name = "Astrid"
    /// `X-Silo-Client-Version`: the marketing version.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
    /// `X-Silo-Client-Build`: the build number beside the marketing version.
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
    /// `X-Silo-Client-Channel`: a direct download, which is how Astrid ships.
    static let channel = "direct"
    /// `X-Silo-Client-Family`: Astrid is a desktop client. The contract's
    /// families are tv, mobile, tablet, desktop and web, and this one decides
    /// which home sections a profile is offered: reading a web-only section
    /// without it answers 404, and claiming to be web would show sections an
    /// administrator meant for the website alone.
    static let family = "desktop"
    /// `X-Silo-Device-Platform`: recorded on the sign-in session, so the server
    /// knows what kind of device the session came from. The contract is
    /// explicit that this is never derived from the user agent.
    static let devicePlatform = "macOS"

    /// The user agent. URLSession sends its own otherwise, which names no app.
    static var userAgent: String {
        "Astrid/\(version) (\(devicePlatform))"
    }

    /// Adds the identity headers a request carries on every endpoint, and
    /// `Accept-Language`: the language on screen, one tag, as Silo's client
    /// translation architecture describes (a hint for text the server renders
    /// for that request; text bound to a profile uses `ui.app_language`).
    static func apply(to request: inout URLRequest) {
        request.setValue(name, forHTTPHeaderField: "X-Silo-Client")
        request.setValue(version, forHTTPHeaderField: "X-Silo-Client-Version")
        request.setValue(build, forHTTPHeaderField: "X-Silo-Client-Build")
        request.setValue(channel, forHTTPHeaderField: "X-Silo-Client-Channel")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(ActiveLanguage.current, forHTTPHeaderField: "Accept-Language")
    }

    /// Adds the headers only some endpoints declare, for the clients whose
    /// requests reach those endpoints.
    ///
    /// They are sent together with the common identity so a server either
    /// knows the device or knows nothing of it, never half of it.
    static func applyDeviceHeaders(to request: inout URLRequest) {
        request.setValue(family, forHTTPHeaderField: "X-Silo-Client-Family")
    }
}
