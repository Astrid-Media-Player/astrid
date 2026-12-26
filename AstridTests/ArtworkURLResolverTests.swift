//
//  ArtworkURLResolverTests.swift
//  AstridTests
//
//  The single resolution rule for Silo artwork references: absolute storage
//  URLs stay byte-for-byte, root-relative signed routes join the acting server
//  base with its reverse-proxy prefix, and unsafe or malformed references fail
//  before any request is dispatched.
//

import Foundation
import Testing

@testable import Astrid

struct ArtworkURLResolverTests {
    private let server = URL(string: "https://silo.example.com")!
    private let proxied = URL(string: "https://example.com/silo")!
    private let local = URL(string: "http://192.168.1.5:8090")!

    @Test
    func absoluteHTTPSArtworkKeepsSchemeHostPathAndQuery() throws {
        let raw = "https://t3.storage.dev/silo-server/public_data/movies/550/poster/w500.rev.webp"
            + "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Date=20261221T000000Z"
            + "&X-Amz-Signature=abc%2Bdef"
        let resolved = try ArtworkURLResolver.resolve(raw, against: server).get()
        #expect(!resolved.wasRelative)
        #expect(resolved.string == raw)
        #expect(resolved.url.absoluteString == raw)
        #expect(resolved.url.query?.contains("X-Amz-Signature=abc%2Bdef") == true)
    }

    @Test
    func s3PresignedURLsPassThroughWithoutReencoding() throws {
        let raw = "https://bucket.example.test/artwork/poster.webp"
            + "?X-Amz-Credential=AKIA%2F20261221%2Fus-east-1%2Fs3%2Faws4_request"
            + "&X-Amz-Expires=273600&X-Amz-Signature=deadbeef"
        let resolved = try ArtworkURLResolver.resolve(raw, against: proxied).get()
        #expect(resolved.string == raw)
        #expect(ArtworkURLResolver.displayString(raw, against: proxied) == raw)
    }

    @Test
    func relativeSignedArtworkResolvesAgainstServerOrigin() throws {
        let raw = "/api/v2/artwork/local/movies/heat/poster/w500.rev.webp?exp=1795503600&sig=abc_def-ghi"
        let resolved = try ArtworkURLResolver.resolve(raw, against: URL(string: "https://demo.siloserver.org")!).get()
        #expect(resolved.wasRelative)
        #expect(resolved.string == "https://demo.siloserver.org" + raw)
        #expect(resolved.url.absoluteString == "https://demo.siloserver.org" + raw)
        #expect(resolved.url.path() == "/api/v2/artwork/local/movies/heat/poster/w500.rev.webp")
        #expect(resolved.url.query() == "exp=1795503600&sig=abc_def-ghi")
    }

    @Test
    func relativeArtworkKeepsReverseProxyPathPrefix() throws {
        let raw = "/api/v2/artwork/local/movies/heat/poster/w500.rev.webp?exp=1&sig=abc"
        let resolved = try ArtworkURLResolver.resolve(raw, against: proxied).get()
        #expect(resolved.string == "https://example.com/silo" + raw)
        // An already-prefixed path is not prefixed twice.
        let prefixed = try ArtworkURLResolver.resolve("/silo/api/v2/artwork/local/x.webp?exp=1&sig=x", against: proxied).get()
        #expect(prefixed.string == "https://example.com/silo/api/v2/artwork/local/x.webp?exp=1&sig=x")
    }

    @Test
    func profilePresetResolutionKeepsTheQueryInsideTheConfiguredServer() throws {
        let raw = "/api/v2/profile-avatars/farm-cow.5d41402abc4b2a76b9719d911017c592.png?exp=1767225600&sig=abc%2Bdef"
        let expected = "https://example.com/silo" + raw
        let resolved = try #require(ArtworkURLResolver.profilePhotoURL(raw, against: proxied))
        #expect(resolved.absoluteString == expected)
        #expect(ArtworkURLResolver.isSignedPreset(resolved))
        #expect(ArtworkURLResolver.profilePhotoURL(expected, against: proxied) == resolved)

        for origin in [
            "https://example.com",
            "https://example.com:8443/silo",
            "https://another.example.com/silo",
            "https://user@example.com/silo",
            "https://example.com/silo/%2e%2e"
        ] {
            #expect(ArtworkURLResolver.profilePhotoURL(origin + raw, against: proxied) == nil)
        }
    }

    @Test
    func httpAndHTTPSOriginsArePreserved() throws {
        #expect(try ArtworkURLResolver.resolve("/profile-avatars/farm-cow.png", against: local).get().string
            == "http://192.168.1.5:8090/profile-avatars/farm-cow.png")
        #expect(try ArtworkURLResolver.resolve("/profile-avatars/farm-cow.png", against: server).get().string
            == "https://silo.example.com/profile-avatars/farm-cow.png")
    }

    @Test
    func protocolRelativeAndRelativePathsJoinTheServerBase() throws {
        #expect(try ArtworkURLResolver.resolve("//cdn.example.test/a.webp?x=1", against: server).get().string
            == "https://cdn.example.test/a.webp?x=1")
        #expect(try ArtworkURLResolver.resolve("api/v2/artwork/a.webp", against: proxied).get().string
            == "https://example.com/silo/api/v2/artwork/a.webp")
    }

    @Test
    func profilePresetPluginAndStorageShapesResolve() throws {
        let cases = [
            ("/profile-avatars/farm-cow.png", "https://silo.example.com/profile-avatars/farm-cow.png"),
            ("/profile-avatars/7/p/abc123/w256.webp?exp=1&sig=s", "https://silo.example.com/profile-avatars/7/p/abc123/w256.webp?exp=1&sig=s"),
            ("/api/v2/plugin-content/plugin-assets/3/icon.png", "https://silo.example.com/api/v2/plugin-content/plugin-assets/3/icon.png"),
            ("/api/v2/images/collections/abc/poster?exp=1&sig=x", "https://silo.example.com/api/v2/images/collections/abc/poster?exp=1&sig=x"),
            ("https://public.example.test/bucket/poster.webp", "https://public.example.test/bucket/poster.webp"),
            ("https://private.example.test/bucket/a.webp?token=secret", "https://private.example.test/bucket/a.webp?token=secret")
        ]
        for (raw, expected) in cases {
            #expect(try ArtworkURLResolver.resolve(raw, against: server).get().string == expected)
        }
    }

    @Test
    func invalidUnsafeAndMissingReferencesFail() {
        #expect(ArtworkURLResolver.resolve("", against: server) == .failure(.empty))
        #expect(ArtworkURLResolver.resolve("   ", against: server) == .failure(.empty))
        #expect(ArtworkURLResolver.resolve(nil as String?, against: server) == .failure(.empty))
        #expect(ArtworkURLResolver.resolve("not a url", against: server) == .failure(.invalidURL))
        #expect(ArtworkURLResolver.resolve("javascript:alert(1)", against: server) == .failure(.unsupportedScheme("javascript")))
        #expect(ArtworkURLResolver.resolve("file:///etc/passwd", against: server) == .failure(.unsupportedScheme("file")))
        #expect(ArtworkURLResolver.resolve("ftp://example.test/a.webp", against: server) == .failure(.unsupportedScheme("ftp")))
        #expect(ArtworkURLResolver.resolve("https://", against: server) == .failure(.invalidURL))
        #expect(ArtworkURLResolver.resolve("/api/v2/artwork/a.webp", against: nil) == .failure(.invalidBaseURL))
        #expect(ArtworkURLResolver.displayString("file:///etc/passwd", against: server) == nil)
        #expect(ArtworkURLResolver.displayString(nil as String?, against: server) == nil)
    }

    @Test
    func dataImagePreviewsPassThroughForDisplayOnly() {
        let preview = "data:image/webp;base64,UklGRg=="
        #expect(ArtworkURLResolver.displayString(preview, against: server) == preview)
        #expect(ArtworkURLResolver.resolve(preview, against: server) == .failure(.unsupportedScheme("data")))
    }

    @Test
    func sameServerCheckRespectsOriginAndPrefix() {
        let own = URL(string: "https://example.com/silo/api/v2/artwork/a.webp?exp=1&sig=x")!
        let outside = URL(string: "https://example.com/other/a.webp")!
        let storage = URL(string: "https://t3.storage.dev/silo-server/a.webp")!
        #expect(ArtworkURLResolver.isSameServer(own, as: proxied))
        #expect(!ArtworkURLResolver.isSameServer(outside, as: proxied))
        #expect(!ArtworkURLResolver.isSameServer(storage, as: proxied))
        #expect(ArtworkURLResolver.isSameServer(URL(string: "https://silo.example.com/api/v2/artwork/a")!, as: server))
        #expect(!ArtworkURLResolver.isSameServer(URL(string: "http://silo.example.com/api/v2/artwork/a")!, as: server))
    }

    @Test
    func serverIdentitySeparatesHostsAndPrefixes() {
        #expect(ArtworkURLResolver.serverIdentity(for: server) == "https://silo.example.com")
        #expect(ArtworkURLResolver.serverIdentity(for: proxied) == "https://example.com/silo")
        #expect(ArtworkURLResolver.serverIdentity(for: server) != ArtworkURLResolver.serverIdentity(for: proxied))
    }
}
