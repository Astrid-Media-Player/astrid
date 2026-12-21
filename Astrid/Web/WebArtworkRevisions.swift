//
//  WebArtworkRevisions.swift
//  Astrid
//
//  Per-item artwork revision stamps for the hosted frontend.
//
//  Silo serves catalog artwork from URLs that are presigned, content-revisioned
//  and cacheable (`Cache-Control: immutable`). When a curator replaces an item's
//  poster or backdrop through the metadata editor's Images tab, the server can
//  hand out a URL that is byte-for-byte identical to the one the web view is
//  already showing (re-applying the image the item already serves, or a storage
//  backend that keeps the same key). WKWebView then keeps reusing its decoded
//  image from memory and the poster never changes on screen.
//
//  This store keeps a small monotonic revision per `content_id`, bumped every
//  time the bridge confirms an artwork change for that item. For artwork the
//  Astrid server serves itself (a root-relative `/api/v2/artwork/...` path or
//  an absolute URL on the acting server's own origin) the bridge appends the
//  revision as a query token, so the image element requests a fresh resource
//  for that item only; the server's artwork route reads only `exp` and `sig`
//  and ignores the extra parameter.
//
//  Off-server storage URLs (S3 presigned URLs, CDN token URLs) are never
//  modified: their signature covers the exact query string and an added
//  parameter would make the server refuse the image. Those URLs already carry
//  the artwork's content revision in their path, so replacing the artwork
//  changes the URL on its own.
//

import Foundation

/// Monotonic per-item artwork revisions for URLs sent to the web view.
nonisolated final class WebArtworkRevisions: @unchecked Sendable {
    private let lock = NSLock()
    private var revisions: [String: Int] = [:]

    /// The current revision for an item (0 until its artwork changed this run).
    func revision(for itemID: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return revisions[itemID] ?? 0
    }

    /// Records that the item's artwork changed on the server and returns the
    /// new revision. Every artwork URL for the item carries it so the web view
    /// fetches the fresh bytes even when the URL itself did not change.
    @discardableResult
    func bump(for itemID: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let next = (revisions[itemID] ?? 0) + 1
        revisions[itemID] = next
        return next
    }

    /// Drops all revision records (profile change, sign-out).
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        revisions = [:]
    }

    /// Applies the item's current revision token to an artwork URL the acting
    /// server serves itself, leaving URLs for other items (and non-URL values)
    /// unchanged. Off-server presigned/CDN URLs are returned untouched: their
    /// query string is part of the signature, and adding a parameter would
    /// break the image. `serverBaseURL` is the acting server's origin: a URL
    /// with the same scheme, host and port (or a root-relative path) is the
    /// server's own; anything else is left alone.
    func stamped(_ urlString: String?, for itemID: String, serverBaseURL: URL?) -> String? {
        guard let urlString, !urlString.isEmpty else { return urlString }
        let revision = revision(for: itemID)
        guard revision > 0 else { return urlString }
        guard Self.isServerServed(urlString, serverBaseURL: serverBaseURL) else { return urlString }
        return Self.appending(revision: revision, to: urlString)
    }

    /// Whether an artwork URL is served by the acting server itself (so an
    /// extra unsigned query parameter is safe), as opposed to an off-server
    /// presigned/CDN URL. A root-relative path is the server's; an absolute URL
    /// is the server's when its scheme, host and port match the server base.
    nonisolated static func isServerServed(_ urlString: String, serverBaseURL: URL?) -> Bool {
        guard let url = URL(string: urlString), let scheme = url.scheme, !scheme.isEmpty else {
            // A root-relative path (no scheme) is the server's own route.
            return !urlString.contains("://")
        }
        guard let base = serverBaseURL,
              let baseScheme = base.scheme?.lowercased(),
              let baseHost = base.host?.lowercased(),
              let host = url.host?.lowercased() else {
            return false
        }
        return scheme.lowercased() == baseScheme && host == baseHost && url.port == base.port
    }

    /// Appends `astridArtworkRevision=<revision>` to the URL's query. Works for
    /// path-relative and absolute URLs alike and preserves any existing query.
    nonisolated static func appending(revision: Int, to urlString: String) -> String {
        var components = URLComponents(string: urlString)
        var items = components?.queryItems ?? []
        if let index = items.firstIndex(where: { $0.name == queryName }) {
            items[index] = URLQueryItem(name: queryName, value: String(revision))
        } else {
            items.append(URLQueryItem(name: queryName, value: String(revision)))
        }
        components?.queryItems = items
        if let result = components?.string {
            return result
        }
        // A value that cannot be parsed as a URL component set (an unusual
        // provider URL): keep the existing separator semantics.
        if let hash = urlString.firstIndex(of: "#") {
            let base = urlString[..<hash]
            let fragment = urlString[hash...]
            let separator = base.contains("?") ? "&" : "?"
            return "\(base)\(separator)\(queryName)=\(revision)\(fragment)"
        }
        let separator = urlString.contains("?") ? "&" : "?"
        return "\(urlString)\(separator)\(queryName)=\(revision)"
    }

    /// The query parameter that carries the revision token.
    static let queryName = "astridArtworkRevision"
}
