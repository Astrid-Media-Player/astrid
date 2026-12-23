//
//  DownloadRequestURL.swift
//  Astrid
//
//  Download routes built from the documented patterns in
//  `contracts/api/v2/openapi.json`. Identifiers are escaped as one path segment.
//

import Foundation

nonisolated enum DownloadRequestURL {
    static func downloads(baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads", baseURL: baseURL)
    }

    static func download(id: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads/\(escaped(id))", baseURL: baseURL)
    }

    static func file(id: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads/\(escaped(id))/file", baseURL: baseURL)
    }

    static func manifest(id: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads/\(escaped(id))/manifest", baseURL: baseURL)
    }

    static func prepare(id: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads/\(escaped(id))/prepare", baseURL: baseURL)
    }

    static func subscriptions(baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads/subscriptions", baseURL: baseURL)
    }

    static func subscription(id: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads/subscriptions/\(escaped(id))", baseURL: baseURL)
    }

    static func subscriptionSync(baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/downloads/subscriptions/sync", baseURL: baseURL)
    }

    static func progressSync(baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/sync/progress", baseURL: baseURL)
    }

    /// A server-supplied download asset path (artwork or subtitle). The paths
    /// are authenticated references on the same server; a value that is not a
    /// usable path is nil rather than guessed.
    static func asset(_ path: String, baseURL: URL) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        return SiloRequestURL.make(path: path, baseURL: baseURL)
    }

    static func withCursor(_ url: URL, cursor: String?) -> URL {
        guard let cursor, !cursor.isEmpty,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "cursor", value: cursor))
        components.queryItems = items
        return components.url ?? url
    }

    private static func escaped(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
