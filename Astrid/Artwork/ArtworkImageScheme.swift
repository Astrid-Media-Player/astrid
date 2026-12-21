//
//  ArtworkImageScheme.swift
//  Astrid
//
//  The web host's private image scheme. React never fetches artwork itself:
//  every `<img>` source is an absolute URL resolved by native code, and the
//  browser wraps it as `astrid-artwork://image?url=...&kind=...&media=...`.
//  The scheme handler feeds that request through the shared image pipeline, so
//  WebKit and the native SwiftUI views share URL resolution, credentials,
//  caching, redirect handling, decoding and diagnostics.
//

import Foundation

nonisolated enum ArtworkImageScheme {
    static let scheme = "astrid-artwork"
    static let host = "image"

    struct Request: Equatable, Sendable {
        let resolvedURL: URL
        let kind: ArtworkKind
        let mediaID: String?
    }

    /// Builds the scheme URL for an already-resolved absolute artwork URL.
    /// Data URLs and non-http(s) values are returned unchanged so callers can
    /// pass them straight to an `<img>` when appropriate.
    static func url(for resolved: String, kind: ArtworkKind = .unknown, mediaID: String? = nil) -> String {
        let trimmed = resolved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return resolved
        }
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = host
        var items = [URLQueryItem(name: "url", value: trimmed)]
        if kind != .unknown {
            items.append(URLQueryItem(name: "kind", value: kind.rawValue))
        }
        if let mediaID, !mediaID.isEmpty {
            items.append(URLQueryItem(name: "media", value: mediaID))
        }
        components.queryItems = items
        return components.string ?? resolved
    }

    /// Parses a scheme request. Returns nil for a malformed request or a
    /// target that is not http(s).
    static func parse(_ url: URL) -> Request? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems,
              let raw = items.first(where: { $0.name == "url" })?.value,
              let target = URL(string: raw),
              let targetScheme = target.scheme?.lowercased(),
              targetScheme == "http" || targetScheme == "https",
              let host = target.host, !host.isEmpty else {
            return nil
        }
        let kind = items.first(where: { $0.name == "kind" })?.value
            .flatMap(ArtworkKind.init(rawValue:)) ?? .unknown
        let mediaID = items.first(where: { $0.name == "media" })?.value
        return Request(
            resolvedURL: target,
            kind: kind,
            mediaID: mediaID?.isEmpty == true ? nil : mediaID
        )
    }
}
