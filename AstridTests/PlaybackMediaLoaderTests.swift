//
//  PlaybackMediaLoaderTests.swift
//  AstridTests
//
//  The credential must reach only the documented media route families on the
//  configured server. Everything else is refused, including a URL a playlist
//  could try to redirect it to.
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackMediaLoaderTests {

    private let loader = PlaybackMediaLoader(
        serverBaseURL: URL(string: "https://silo.example.com")!,
        credentials: { MediaCredentials(accessToken: "token", profileID: "p") })

    // MARK: - Accepted routes

    @Test(arguments: [
        "/api/v2/stream/session-1",
        "/api/v2/stream/session-1?seek=120",
        "/api/v2/playback/transcode/session-1/master.m3u8",
        "/api/v2/playback/transcode/session-1/st/abc/master.m3u8",
        "/api/v2/playback/transcode/session-1/segment/seg0.m4s",
        "/api/v2/playback/transcode/session-1/segment/seg0.m4s?silo_transport=gen2"
    ])
    func aPlanMediaURLIsOpenedOnTheLoaderScheme(_ path: String) throws {
        let url = try loader.playerURL(for: path)
        #expect(url.scheme == PlaybackMediaLoader.scheme)
        #expect(url.host == "silo.example.com")
        // The real URL is recovered for the outbound request.
        let real = try #require(loader.realURL(for: url))
        #expect(real.scheme == "https")
        #expect(real.path == String(path.split(separator: "?").first ?? ""))
    }

    /// A query parameter is replayed exactly, in order: the plan's
    /// `silo_transport` and `silo_rendition` must survive (§4.2).
    @Test
    func queryParametersArePreservedInOrder() throws {
        let path = "/api/v2/playback/transcode/s/master.m3u8?st=abc&silo_transport=gen2&silo_rendition=video"
        let url = try loader.playerURL(for: path)
        let real = try #require(loader.realURL(for: url))
        #expect(real.absoluteString == "https://silo.example.com\(path)")
    }

    @Test
    func aBaseURLWithAPathPrefixKeepsIt() throws {
        let prefixed = PlaybackMediaLoader(
            serverBaseURL: URL(string: "https://example.com/silo")!,
            credentials: { nil })
        let url = try prefixed.playerURL(for: "/api/v2/stream/session-1")
        let real = try #require(prefixed.realURL(for: url))
        #expect(real.path == "/silo/api/v2/stream/session-1")
    }

    /// A plan's URL is relative to the API root. A route published already
    /// carrying the proxy prefix is not prefixed twice.
    @Test
    func aRouteThatAlreadyCarriesThePrefixIsNotDoubled() throws {
        let prefixed = PlaybackMediaLoader(
            serverBaseURL: URL(string: "https://example.com/silo")!,
            credentials: { nil })
        let url = try prefixed.playerURL(for: "/silo/api/v2/stream/session-1")
        let real = try #require(prefixed.realURL(for: url))
        #expect(real.path == "/silo/api/v2/stream/session-1")
    }

    // MARK: - Refused

    @Test(arguments: [
        // Another origin: the credential must never follow a plan elsewhere.
        "https://evil.example.net/api/v2/stream/session-1",
        // Same host, wrong scheme.
        "http://silo.example.com/api/v2/stream/session-1",
        "//evil.example.net/api/v2/stream/session-1",
        // Same origin, a route the contract does not publish as media.
        "/api/v2/admin/users",
        "/api/v2/watch/42",
        "/etc/passwd"
    ])
    func aURLOutsideTheMediaContractIsRefused(_ path: String) {
        #expect(throws: PlaybackMediaError.self) {
            _ = try loader.playerURL(for: path)
        }
    }

    @Test
    func aSubtitleSidecarRouteIsNotAMediaRoute() {
        // Subtitle artifacts share the `/stream/` prefix but are fetched by the
        // app with the same credential, not by the player. The media loader
        // admits only the media route families (PLAYBACK.md §3.3).
        #expect(throws: PlaybackMediaError.self) {
            _ = try loader.playerURL(for: "/api/v2/stream/s-1/subtitles/0.vtt?file_id=42")
        }
        #expect(throws: PlaybackMediaError.self) {
            _ = try loader.playerURL(for: "/api/v2/stream/s-1/subtitles/0/fonts?file_id=42")
        }
    }

    /// The loader asks for credentials per request, so a rotated token is used
    /// by the next request without reloading the stream.
    @Test
    func credentialsAreReadPerRequestRatherThanCaptured() async throws {
        let host = SiloStubHost([
            SiloStubResponse(status: 206, headers: ["Content-Range": "bytes 0-1/4"], body: Data("ab".utf8)),
            SiloStubResponse(status: 206, headers: ["Content-Range": "bytes 2-3/4"], body: Data("cd".utf8))
        ])
        defer { host.tearDown() }
        let provider = RotatingCredentials(MediaCredentials(accessToken: "first", profileID: "p1"))
        let rotating = PlaybackMediaLoader(
            serverBaseURL: host.baseURL,
            credentials: { provider.current() },
            session: SiloStubProtocol.session(),
            diagnostics: SiloDiagnostics())
        let url = try rotating.playerURL(for: "/api/v2/stream/s-1?seek=120")

        let first = try await load(rotating, url: url, offset: 0)
        provider.replace(with: MediaCredentials(accessToken: "second", profileID: "p2"))
        let second = try await load(rotating, url: url, offset: 2)

        #expect(first.data == Data("ab".utf8))
        #expect(second.data == Data("cd".utf8))
        let requests = host.captured
        let expectedURL = host.baseURL.absoluteString + "/api/v2/stream/s-1?seek=120"
        #expect(requests.map(\.method) == ["GET", "GET"])
        #expect(requests.map(\.url.absoluteString) == [expectedURL, expectedURL])
        #expect(requests.map { $0.header("Range") } == ["bytes=0-1", "bytes=2-3"])
        #expect(requests.map { $0.header("Authorization") } == ["Bearer first", "Bearer second"])
        #expect(requests.map { $0.header("X-Profile-Id") } == ["p1", "p2"])

        provider.replace(with: nil)
        #expect(throws: PlaybackMediaError.noCredential) {
            try rotating.load(from: url) { _ in Issue.record("An unsigned request was sent") }
        }
        #expect(host.captured.count == 2)
    }

    @Test
    func aDerivedMediaRequestMustStayOnTheServerAndInTheMediaRoutes() throws {
        let server = SiloStubHost([.noContent])
        let other = SiloStubHost([.noContent])
        defer {
            server.tearDown()
            other.tearDown()
        }
        let scoped = PlaybackMediaLoader(
            serverBaseURL: server.baseURL,
            credentials: { MediaCredentials(accessToken: "token", profileID: "p") },
            session: SiloStubProtocol.session(),
            diagnostics: SiloDiagnostics())
        let foreignURL = try #require(URL(string: "astrid-media://\(other.host):8090/api/v2/stream/s-1"))
        let adminURL = try #require(URL(string: "astrid-media://\(server.host):8090/api/v2/admin/users"))
        for url in [foreignURL, adminURL] {
            #expect(throws: PlaybackMediaError.refusedURL(url.absoluteString)) {
                try scoped.load(from: url) { _ in Issue.record("An out-of-scope request was sent") }
            }
        }
        #expect(server.captured.isEmpty)
        #expect(other.captured.isEmpty)
    }

    private func load(_ loader: PlaybackMediaLoader, url: URL, offset: Int64) async throws
        -> PlaybackMediaLoader.MediaResponse {
        try await withCheckedThrowingContinuation { continuation in
            do {
                try loader.load(from: url, range: (offset, 2)) { continuation.resume(with: $0) }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

/// A credential source whose answer changes, standing in for a token refresh.
private final class RotatingCredentials: @unchecked Sendable {
    private let lock = NSLock()
    private var value: MediaCredentials?

    init(_ value: MediaCredentials) { self.value = value }

    func current() -> MediaCredentials? {
        lock.withLock { value }
    }

    func replace(with value: MediaCredentials?) {
        lock.withLock { self.value = value }
    }
}
