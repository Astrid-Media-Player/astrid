//
//  WebDevelopmentServer.swift
//  Astrid
//
//  Live frontend development: the WKWebView loads the local Vite dev server
//  (HMR) instead of the packaged `WebAssets`. Selected by the Debug-only
//  `ASTRID_WEB_DEV_SERVER` environment variable (set by Scripts/start-dev.sh, or
//  enabled in the Astrid scheme's Run ▸ Arguments tab; see README.md).
//
//  Release builds are compiled with `#if DEBUG` excluded: the development
//  server URL, the default port and the environment-variable switch do not
//  exist in a Release binary, so a release build can never depend on a dev
//  server even if the environment variable is set.
//

import Foundation

#if DEBUG

/// The explicit development-server selection. Only compiled into Debug builds.
enum WebDevelopmentServer {
    /// Set to `1` (or an explicit loopback dev-server origin) to load the Vite
    /// dev server instead of the packaged bundle.
    static let environmentVariable = "ASTRID_WEB_DEV_SERVER"
    /// Overrides the port while keeping the loopback host and `/` path.
    static let portEnvironmentVariable = "ASTRID_WEB_DEV_SERVER_PORT"
    /// The Vite dev server (`Frontend/package.json` `dev:webview`).
    static let defaultPort = 5173

    /// A validated loopback development-server origin, or nil to load the
    /// packaged bundle. Only an explicit loopback `http://127.0.0.1:<port>`
    /// URL is accepted — never a remote host, never HTTPS, never a path.
    static func resolvedURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        guard let raw = environment[environmentVariable]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw == "0" || raw.lowercased() == "false" {
            return nil
        }
        if raw == "1" || raw.lowercased() == "true" {
            return defaultURL(environment: environment)
        }
        if let url = URL(string: raw), isLoopbackDevServer(url) {
            return url
        }
        return nil
    }

    static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let rawPort = environment[portEnvironmentVariable]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = rawPort.flatMap(Int.init).flatMap { (1...65_535).contains($0) ? $0 : nil } ?? defaultPort
        return URL(string: "http://127.0.0.1:\(port)/")
    }

    /// The `scheme://host:port` origin of a validated dev-server URL, for the
    /// navigation delegate's origin check.
    static func origin(of url: URL) -> URLComponents? {
        guard isLoopbackDevServer(url) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)
    }

    /// True for `http://127.0.0.1:<port>/` or `http://localhost:<port>/` with no
    /// credentials, query or fragment. The Vite server binds to 127.0.0.1 only.
    static func isLoopbackDevServer(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http",
              let host = url.host?.lowercased(), host == "127.0.0.1" || host == "localhost",
              let port = url.port, (1...65_535).contains(port),
              url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              url.path == "/" || url.path.isEmpty,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        // `URL` normalises `http://user@127.0.0.1:5173/` into user "",
        // credentials; refuse any userinfo component at all.
        return components.user == nil && components.password == nil
    }
}

#endif
