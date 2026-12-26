//
//  PlaybackMediaLoader.swift
//  Astrid
//

import AVFoundation
import Foundation
import OSLog

/// Serves AVPlayer's media requests with the account credential attached.
///
/// **Not wired into the engine.** This implements `header_authenticated_media_v1`,
/// whose URLs are relative and credential-free. The header does reach every
/// request a real AVPlayer makes, but a custom-scheme asset does not play real
/// media (PLAYBACK.md §3.3, gate G1 reopened), so the engine opens the plan's
/// signed URLs directly instead. This type is kept because its URL scoping and
/// per-request credential handling are correct and will be needed if spike S-1
/// finds a way to make the custom-scheme path play.
///
/// The loader also keeps the credential's scope bounded: only the documented
/// media route families are admitted, so a playlist cannot point the credential
/// somewhere else (protocol §4.1).
nonisolated final class PlaybackMediaLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    /// The scheme a plan's media URL is opened on.
    static let scheme = "astrid-media"

    private let serverBaseURL: URL
    /// Resolved per request so a token refresh mid-playback is picked up
    /// without restarting the stream.
    private let credentials: @Sendable () -> MediaCredentials?
    private let session: URLSession
    private let allowedPathPrefixes: [String]
    private let diagnostics: SiloDiagnostics

    private static let logger = Logger(subsystem: "com.astrid.playback", category: "media")

    init(
        serverBaseURL: URL,
        allowedPathPrefixes: [String] = PlaybackMediaLoader.defaultAllowedPathPrefixes,
        credentials: @escaping @Sendable () -> MediaCredentials?,
        session: URLSession? = nil,
        diagnostics: SiloDiagnostics = .shared
    ) {
        self.serverBaseURL = serverBaseURL
        self.allowedPathPrefixes = allowedPathPrefixes
        self.credentials = credentials
        self.diagnostics = diagnostics
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.waitsForConnectivity = false
            // The player decides its own timeouts; a stream is long-lived.
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 3600
            self.session = URLSession(configuration: configuration, delegate: RedirectRefusal(),
                                      delegateQueue: nil)
        }
        super.init()
    }

    /// The documented media routes (§4.2). A plan never publishes anything else
    /// in header-authenticated mode.
    static let defaultAllowedPathPrefixes = [
        "/api/v2/stream/",
        "/api/v2/playback/transcode/",
        "/api/v2/playback/segments/"
    ]

    deinit {
        session.finishTasksAndInvalidate()
    }

    // MARK: - Opening a plan's media

    /// The URL to open in AVPlayer for a plan's media URL.
    ///
    /// A relative URL is resolved against the server, then re-schemed so the
    /// loader sees every derived request. The URL is otherwise replayed exactly
    /// as issued: query parameters are preserved in order, including any
    /// `silo_transport` or `silo_rendition` the plan added.
    func playerURL(for planMediaURL: String) throws -> URL {
        guard let components = URLComponents(string: planMediaURL),
              let relative = try scopeComponents(components) else {
            throw PlaybackMediaError.refusedURL(planMediaURL)
        }
        var reSchemed = relative
        reSchemed.scheme = Self.scheme
        guard let url = reSchemed.url else {
            throw PlaybackMediaError.refusedURL(planMediaURL)
        }
        return url
    }

    /// Validates that a URL belongs to this server and a media route family.
    ///
    /// Header-authenticated media is always relative, so an absolute URL is a
    /// contract violation: the credential must never be sent to an origin the
    /// plan chose.
    func scopeComponents(_ components: URLComponents) throws -> URLComponents? {
        guard let base = URLComponents(url: serverBaseURL, resolvingAgainstBaseURL: false) else {
            throw PlaybackMediaError.refusedURL(components.string ?? "")
        }
        var resolved = components

        if let scheme = components.scheme, !scheme.isEmpty {
            // Absolute: must already be this server, same origin and same scheme.
            guard scheme.lowercased() == base.scheme?.lowercased(),
                  components.host?.lowercased() == base.host?.lowercased(),
                  components.port == base.port else {
                Self.logger.debug("Refused absolute media URL outside the server origin")
                throw PlaybackMediaError.refusedURL(components.string ?? "")
            }
        } else {
            guard components.host == nil, components.port == nil else {
                throw PlaybackMediaError.refusedURL(components.string ?? "")
            }
            resolved.scheme = base.scheme
            resolved.host = base.host
            resolved.port = base.port
        }
        resolved.fragment = nil
        guard resolved.user == nil, resolved.password == nil else {
            throw PlaybackMediaError.refusedURL(components.string ?? "")
        }

        let path = resolved.path
        // A server behind a reverse proxy may carry a path prefix
        // (`https://example.com/silo`), and a plan's media URL is relative to
        // the API root, so neither the saved base path nor the prefixed one is
        // assumed: the URL is anchored there first, then checked against the
        // documented route families.
        let basePath = base.path.hasSuffix("/") ? String(base.path.dropLast()) : base.path
        var routedPath = path
        if !basePath.isEmpty, path.hasPrefix(basePath + "/api/") {
            routedPath = String(path.dropFirst(basePath.count))
        } else if !path.hasPrefix("/api/") {
            throw PlaybackMediaError.refusedURL(components.string ?? "")
        }
        guard isDocumentedMediaRoute(routedPath) else {
            Self.logger.debug("Refused media URL outside the documented route families")
            throw PlaybackMediaError.refusedURL(components.string ?? "")
        }
        // Outside a proxy prefix the route is real from the API root; a prefixed
        // server needs the prefix in front of it.
        resolved.path = basePath.isEmpty ? path : basePath + routedPath
        return resolved
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let loaderURL = loadingRequest.request.url else {
            loadingRequest.finishLoading(with: PlaybackMediaError.refusedURL(""))
            return true
        }
        let range = loadingRequest.dataRequest.map {
            (offset: $0.requestedOffset, length: $0.requestedLength)
        }
        do {
            try load(from: loaderURL, range: range) { result in
                switch result {
                case .success(let response):
                    Self.finish(loadingRequest, data: response.data, http: response.http)
                case .failure(let error):
                    loadingRequest.finishLoading(with: error)
                }
            }
        } catch {
            loadingRequest.finishLoading(with: error)
        }
        return true
    }

    struct MediaResponse: Sendable {
        let data: Data
        let http: HTTPURLResponse
    }

    /// Sends one scoped request and reports its transport result to the resource loader.
    func load(
        from loaderURL: URL,
        range: (offset: Int64, length: Int)? = nil,
        completion: @escaping @Sendable (Result<MediaResponse, any Error>) -> Void
    ) throws {
        guard let realURL = realURL(for: loaderURL) else {
            throw PlaybackMediaError.refusedURL(loaderURL.absoluteString)
        }
        guard let current = credentials() else {
            throw PlaybackMediaError.noCredential
        }

        var request = URLRequest(url: realURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(current.profileID, forHTTPHeaderField: "X-Profile-Id")
        SiloClientIdentity.apply(to: &request)

        // A request for a bounded number of bytes is forwarded as an exact
        // range, from offset zero included: AVPlayer probes the first bytes with
        // a small range, and answering that with the whole file leaves the item
        // unable to prepare. A request for everything from here to the end has
        // no bound, so no Range is sent and the server ranges its own response.
        if let range, range.length > 0 {
            let offset = max(0, range.offset)
            let end = offset + Int64(range.length) - 1
            request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
        }

        let exchange = diagnostics.begin(
            request: request,
            operation: nil,
            context: SiloDiagnosticContext(
                baseURL: serverBaseURL,
                profileID: current.profileID.isEmpty ? nil : current.profileID,
                hasAccessToken: !current.accessToken.isEmpty,
                client: "media"
            ),
            operationName: "getMedia"
        )
        let task = session.dataTask(with: request) { data, response, error in
            if let error {
                exchange.completeTransportFailure(error)
                completion(.failure(error))
                return
            }
            guard let http = response as? HTTPURLResponse, let data else {
                exchange.completeTransportFailure(URLError(.badServerResponse))
                completion(.failure(PlaybackMediaError.noResponse))
                return
            }
            let contentType = http.value(forHTTPHeaderField: "Content-Type")
            if (200..<300).contains(http.statusCode) {
                exchange.complete(status: http.statusCode, body: data, contentType: contentType)
            } else {
                let problem = try? JSONDecoder().decode(SiloProblem.self, from: data)
                exchange.completeHTTPFailure(
                    status: http.statusCode, body: data, problem: problem, contentType: contentType
                )
            }
            completion(.success(MediaResponse(data: data, http: http)))
        }
        task.resume()
    }

    /// Completes the AVFoundation loading request with the media response.
    private static func finish(
        _ loadingRequest: AVAssetResourceLoadingRequest,
        data: Data,
        http: HTTPURLResponse
    ) {
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = http.value(forHTTPHeaderField: "Content-Type")
            info.isByteRangeAccessSupported = true
            if let length = Int64(http.value(forHTTPHeaderField: "Content-Length") ?? "") {
                info.contentLength = Self.fullLength(from: http, contentLength: length)
            }
        }
        if let dataRequest = loadingRequest.dataRequest {
            dataRequest.respond(with: data)
        }
        loadingRequest.finishLoading()
    }

    /// Whether a route is one a plan publishes as media (§4.2).
    ///
    /// Matched on shape rather than prefix: a subtitle artifact shares the
    /// `/stream/` prefix with the media route, so a prefix test would admit the
    /// very route this exists to keep out.
    private func isDocumentedMediaRoute(_ path: String) -> Bool {
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard segments.count >= 4, segments[0] == "api", segments[1] == "v2" else { return false }
        switch segments[2] {
        case "stream":
            // `/api/v2/stream/{session_id}` and nothing below it.
            return segments.count == 4
        case "playback":
            guard segments.count >= 6, segments[3] == "transcode" else { return false }
            // `.../transcode/{session_id}/master.m3u8`
            if segments.count == 6 { return segments[5] == "master.m3u8" }
            // `.../transcode/{session_id}/st/{st}/master.m3u8`
            if segments.count == 8 { return segments[5] == "st" && segments[7] == "master.m3u8" }
            // `.../transcode/{session_id}/segment/{name}` and its `st/` form
            if segments.count == 7, segments[5] == "segment" { return true }
            if segments.count == 9, segments[5] == "st", segments[7] == "segment" { return true }
            return false
        default:
            return false
        }
    }

    /// Turns the private-scheme URL back into the real one.
    func realURL(for loaderURL: URL) -> URL? {
        guard loaderURL.scheme == Self.scheme,
              var components = URLComponents(url: loaderURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = serverBaseURL.scheme
        return try? scopeComponents(components)?.url
    }

    /// A ranged response reports its own length, but the player needs the whole
    /// resource's length to plan seeks.
    private static func fullLength(from response: HTTPURLResponse, contentLength: Int64) -> Int64 {
        if let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
           let total = contentRange.split(separator: "/").last.flatMap({ Int64($0) }) {
            return total
        }
        return contentLength
    }
}

// MARK: - Credentials

/// What the loader attaches. Read per request, never captured for the life of
/// a stream, so a rotated token is used immediately.
nonisolated struct MediaCredentials: Equatable, Sendable {
    let accessToken: String
    let profileID: String
}

nonisolated enum PlaybackMediaError: Error, Equatable {
    case refusedURL(String)
    case noCredential
    case noResponse
}
