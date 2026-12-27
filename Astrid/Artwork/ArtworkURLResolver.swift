//
//  ArtworkURLResolver.swift
//  Astrid
//
//  One resolution rule for every artwork URL Silo returns.
//
//  Silo publishes artwork as a URI reference (`docs/images-api.md`): a direct
//  object-storage URL (absolute, with its own signature), a root-relative
//  signed server route (`/api/v2/artwork/...`), a profile avatar path
//  (`/profile-avatars/...`), a plugin asset path, or a provider URL passed
//  through while an image is not cached. The bundled web frontend is served
//  from the server's origin, so a root-relative path just works there. Astrid
//  hosts its interface from `file://`, where the same path would resolve to
//  `file:///api/v2/...` and never reach the server. Every artwork path must
//  therefore resolve against the acting server's base URL, including a
//  reverse-proxy path prefix.
//
//  Absolute URLs are kept byte-for-byte: their scheme, host, path and query
//  (including presigned signatures) are never reconstructed, decoded or
//  re-encoded. Root-relative paths are joined to the saved base URL with its
//  path prefix, matching `SiloRequestURL`. A path that already carries the
//  configured prefix is not prefixed twice.
//

import Foundation

/// What kind of artwork a URL names. Carried into diagnostics and the web
/// scheme handler; never used to choose a different resolution rule.
nonisolated enum ArtworkKind: String, Codable, Equatable, Sendable {
    case poster
    case backdrop
    case logo
    case still
    case photo
    case profilePhoto
    case presetAvatar
    case pluginAsset
    case collectionPoster
    case libraryPoster
    case adminPoster
    case unknown
}

nonisolated enum ArtworkURLError: Error, Equatable, Sendable {
    case empty
    case invalidURL
    case unsupportedScheme(String)
    case invalidBaseURL

    var code: String {
        switch self {
        case .empty: "empty_url"
        case .invalidURL: "invalid_url"
        case .unsupportedScheme(let scheme): "unsupported_scheme(\(scheme))"
        case .invalidBaseURL: "invalid_server_origin"
        }
    }
}

nonisolated enum ArtworkURLResolver {
    /// A URL resolved for a native request. Absolute URLs keep their original
    /// string so signed query parameters are never touched; relative paths
    /// carry the joined string as well.
    struct Resolved: Equatable, Sendable {
        let url: URL
        /// The exact string to fetch or show. For an absolute URL this is the
        /// trimmed input, not a re-encoded reconstruction.
        let string: String
        let wasRelative: Bool
    }

    /// A server-supplied artwork reference kept as a URL only when it is an
    /// HTTP(S) URL or a relative path. Internal local-file artwork is never
    /// accepted from decoded server metadata.
    static func safeReferenceURL(_ raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, isSafeReference(trimmed) else { return nil }
        if let scheme = scheme(of: trimmed) {
            let lowered = scheme.lowercased()
            guard lowered == "http" || lowered == "https" else { return nil }
        }
        return URL(string: trimmed)
    }

    /// Resolves a Silo artwork reference against the acting server base URL.
    static func resolve(_ raw: String?, against baseURL: URL?) -> Result<Resolved, ArtworkURLError> {
        guard let raw else { return .failure(.empty) }
        return resolve(raw, against: baseURL)
    }

    static func resolve(_ raw: String, against baseURL: URL?) -> Result<Resolved, ArtworkURLError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard isSafeReference(trimmed) else {
            return .failure(.invalidURL)
        }
        if let scheme = scheme(of: trimmed) {
            return resolveAbsolute(trimmed, scheme: scheme)
        }
        if trimmed.hasPrefix("//") {
            return resolveProtocolRelative(trimmed, baseURL: baseURL)
        }
        return resolveRelative(trimmed, baseURL: baseURL)
    }

    private static func isSafeReference(_ value: String) -> Bool {
        !value.contains(where: { $0.isWhitespace })
            && !value.unicodeScalars.contains(where: { $0.value < 0x20 })
            && !value.contains("\\")
    }

    private static func resolveAbsolute(
        _ raw: String, scheme: String
    ) -> Result<Resolved, ArtworkURLError> {
        let lowered = scheme.lowercased()
        guard lowered == "http" || lowered == "https" else {
            return .failure(.unsupportedScheme(lowered))
        }
        guard let url = URL(string: raw), let host = url.host, !host.isEmpty else {
            return .failure(.invalidURL)
        }
        return .success(Resolved(url: url, string: raw, wasRelative: false))
    }

    private static func resolveProtocolRelative(
        _ raw: String, baseURL: URL?
    ) -> Result<Resolved, ArtworkURLError> {
        guard let baseURL, let scheme = baseURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return .failure(.invalidBaseURL)
        }
        let candidate = scheme + ":" + raw
        guard let url = URL(string: candidate), let host = url.host, !host.isEmpty else {
            return .failure(.invalidURL)
        }
        return .success(Resolved(url: url, string: candidate, wasRelative: true))
    }

    private static func resolveRelative(
        _ raw: String, baseURL: URL?
    ) -> Result<Resolved, ArtworkURLError> {
        guard let baseURL else { return .failure(.invalidBaseURL) }
        guard let base = serverComponents(baseURL) else { return .failure(.invalidBaseURL) }
        let joined = join(relative: raw, to: base)
        guard let url = URL(string: joined), let host = url.host, !host.isEmpty else {
            return .failure(.invalidURL)
        }
        return .success(Resolved(url: url, string: joined, wasRelative: true))
    }

    /// Resolves a URL value carried by a native model. A `URL` decoded from a
    /// root-relative server string has no scheme; resolving its `absoluteString`
    /// against the saved base restores the server origin and prefix.
    static func resolve(_ url: URL?, against baseURL: URL?) -> Result<Resolved, ArtworkURLError> {
        guard let url else { return .failure(.empty) }
        return resolve(url.absoluteString, against: baseURL)
    }

    /// The string to hand to the web payload for display, or nil when the
    /// reference cannot become a safe http(s) URL. `data:image/...` previews
    /// from Silo's local artwork picker pass through unchanged; other data or
    /// file schemes are refused.
    static func displayString(_ raw: String?, against baseURL: URL?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("data:image/") {
            return trimmed
        }
        switch resolve(trimmed, against: baseURL) {
        case .success(let resolved):
            return resolved.string
        case .failure:
            return nil
        }
    }

    static func displayString(_ url: URL?, against baseURL: URL?) -> String? {
        guard let url else { return nil }
        return displayString(url.absoluteString, against: baseURL)
    }

    /// Whether `url` is served by the acting Silo server itself (same origin
    /// and inside the configured reverse-proxy path prefix). Only these
    /// requests may carry Silo credentials or client headers; direct object
    /// storage and provider URLs never receive them.
    static func isSameServer(_ url: URL, as baseURL: URL) -> Bool {
        guard let target = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let base = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let targetScheme = target.scheme?.lowercased(),
              let baseScheme = base.scheme?.lowercased(),
              targetScheme == baseScheme,
              targetScheme == "http" || targetScheme == "https",
              let targetHost = target.host?.lowercased(),
              let baseHost = base.host?.lowercased(),
              targetHost == baseHost,
              effectivePort(scheme: targetScheme, port: target.port)
                == effectivePort(scheme: baseScheme, port: base.port) else {
            return false
        }
        let prefix = normalizedPath(base.percentEncodedPath)
        let path = target.percentEncodedPath
        if prefix.isEmpty { return true }
        return (path == prefix || path.hasPrefix(prefix + "/")) && !hasDotSegment(path)
    }

    /// A proxy resolves `/silo/../other` (however it is escaped) to a sibling
    /// app on the same origin, which must not receive Silo's credentials.
    private static func hasDotSegment(_ percentEncodedPath: String) -> Bool {
        guard let path = percentEncodedPath.removingPercentEncoding else { return true }
        return path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains { $0 == "." || $0 == ".." }
    }

    /// Profile pictures must stay inside the configured server's origin and
    /// reverse-proxy prefix. Keep the original query for signed routes.
    static func profilePhotoURL(_ raw: String, against baseURL: URL) -> URL? {
        guard case .success(let resolved) = resolve(raw, against: baseURL),
              isSameServer(resolved.url, as: baseURL),
              let components = URLComponents(url: resolved.url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil, components.fragment == nil,
              components.percentEncodedPath.split(separator: "/").allSatisfy(isSafeProfilePhotoSegment)
        else { return nil }
        return resolved.url
    }

    /// Classify by route even when the signature is absent or invalid.
    static func isSignedPreset(_ url: URL) -> Bool {
        ("/" + url.path(percentEncoded: false)).contains("/api/v2/profile-avatars/")
    }

    private static func isSafeProfilePhotoSegment(_ segment: Substring) -> Bool {
        guard let decoded = segment.removingPercentEncoding else { return false }
        return decoded != "." && decoded != ".." && !decoded.contains("/")
            && !decoded.contains("\\") && !decoded.contains("%")
    }

    /// The server's path prefix (for example `/silo` in
    /// `https://example.com/silo`), or an empty string at the root.
    static func basePath(of baseURL: URL) -> String {
        guard let components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return ""
        }
        return normalizedPath(components.percentEncodedPath)
    }

    /// A stable identity for cache isolation. Includes the configured origin
    /// and reverse-proxy path prefix, and never any credentials or query.
    static func serverIdentity(for baseURL: URL) -> String {
        guard let base = serverComponents(baseURL) else {
            return baseURL.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return (base.origin + base.path).lowercased()
    }

    /// The server origin without credentials, query or fragment, for
    /// diagnostics. It keeps the scheme, host, port and path prefix.
    static func serverOrigin(for baseURL: URL?) -> String? {
        guard let baseURL, let base = serverComponents(baseURL) else { return nil }
        return base.origin + base.path
    }

    // MARK: - Internals

    private struct ServerComponents {
        let origin: String
        let path: String
    }

    private static func serverComponents(_ baseURL: URL) -> ServerComponents? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            return nil
        }
        components.percentEncodedPath = ""
        guard let origin = components.string, !origin.isEmpty else { return nil }
        return ServerComponents(
            origin: origin,
            path: normalizedPath(URLComponents(url: baseURL, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "")
        )
    }

    private static func scheme(of raw: String) -> String? {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let prefix = raw[..<colon]
        guard let first = prefix.first, first.isLetter else { return nil }
        guard prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }) else {
            return nil
        }
        // A colon after a slash is a path or authority, not a scheme.
        if let slash = raw.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }), slash < colon {
            return nil
        }
        return String(prefix)
    }

    private static func join(relative raw: String, to base: ServerComponents) -> String {
        let boundary = raw.firstIndex(where: { $0 == "?" || $0 == "#" })
        let pathPart = boundary.map { String(raw[..<$0]) } ?? raw
        let suffix = boundary.map { String(raw[$0...]) } ?? ""
        let joinedPath: String
        if pathPart.hasPrefix("/") {
            if !base.path.isEmpty, pathPart == base.path || pathPart.hasPrefix(base.path + "/") {
                joinedPath = pathPart
            } else {
                joinedPath = base.path + pathPart
            }
        } else if pathPart.isEmpty {
            joinedPath = base.path + "/"
        } else {
            joinedPath = base.path + "/" + pathPart
        }
        return base.origin + joinedPath + suffix
    }

    static func normalizedPath(_ path: String) -> String {
        guard !path.isEmpty, path != "/" else { return "" }
        var value = path
        while value.hasSuffix("/") && value.count > 1 { value.removeLast() }
        return value == "/" ? "" : value
    }

    private static func effectivePort(scheme: String, port: Int?) -> Int? {
        if let port { return port }
        switch scheme {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }
}

/// A server context for one artwork request: where relative URLs resolve and
/// which credentials may be attached to same-server requests. External storage
/// and provider URLs never receive these credentials.
nonisolated struct ArtworkServerContext: Equatable, Sendable {
    let baseURL: URL
    let accessToken: String?
    let profileID: String?
    let profileToken: String?

    init(
        baseURL: URL,
        accessToken: String? = nil,
        profileID: String? = nil,
        profileToken: String? = nil
    ) {
        self.baseURL = baseURL
        self.accessToken = accessToken
        self.profileID = profileID
        self.profileToken = profileToken
    }

    init(scope: ProfileScope) {
        self.init(
            baseURL: scope.baseURL,
            accessToken: scope.accessToken,
            profileID: scope.profileID,
            profileToken: scope.profileToken
        )
    }

    var identity: String { ArtworkURLResolver.serverIdentity(for: baseURL) }
    var origin: String? { ArtworkURLResolver.serverOrigin(for: baseURL) }
}
