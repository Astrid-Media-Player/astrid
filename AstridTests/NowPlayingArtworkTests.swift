//
//  NowPlayingArtworkTests.swift
//  AstridTests
//
//  System Now Playing artwork: authenticated delivery through the shared image
//  pipeline, its cache, item transitions, stale-load cancellation and graceful
//  failure handling.
//

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MediaPlayer
import Testing
import UniformTypeIdentifiers

@testable import Astrid

@MainActor
private final class TestNowPlayingInfoCenter: NowPlayingInfoCenterProtocol {
    var nowPlayingInfo: [String: Any]?
    var playbackState: MPNowPlayingPlaybackState = .stopped

    var artwork: MPMediaItemArtwork? {
        nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
    }

    func artworkImage() -> NSImage? {
        artwork?.image(at: CGSize(width: 120, height: 120))
    }
}

/// Resolves each image load only when the test says so, so an older request can
/// be completed after a newer item has already been selected.
private final class ScriptedArtworkLoader: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String: CheckedContinuation<ArtworkImageData, Error>] = [:]
    private var started: [String] = []

    func load(_ request: ArtworkImageRequest) async throws -> ArtworkImageData {
        let key = request.rawURL ?? ""
        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            pending[key] = continuation
            started.append(key)
            lock.unlock()
        }
    }

    func hasStarted(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return started.contains(key)
    }

    func complete(_ key: String, data: Data, pixelWidth: Int, pixelHeight: Int) {
        lock.lock()
        let continuation = pending.removeValue(forKey: key)
        lock.unlock()
        guard let continuation else { return }
        let resolved = URL(string: "https://example.test/\(key)") ?? URL(fileURLWithPath: "/dev/null")
        continuation.resume(returning: ArtworkImageData(
            data: data, mimeType: "image/png", pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            isVector: false, resolvedURL: resolved, cache: .miss))
    }

    func fail(_ key: String, error: Error) {
        lock.lock()
        let continuation = pending.removeValue(forKey: key)
        lock.unlock()
        continuation?.resume(throwing: error)
    }
}

private func makeRasterPNG(width: Int, height: Int, red: CGFloat = 1, green: CGFloat = 0) -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Could not create a test image context")
    }
    context.setFillColor(CGColor(red: red, green: green, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else {
        fatalError("Could not create a test image")
    }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Could not create a test image destination")
    }
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

private func artworkRequest(_ rawURL: String, kind: ArtworkKind = .poster) -> ArtworkImageRequest {
    ArtworkImageRequest(rawURL: rawURL, kind: kind, mediaID: "movie:1", server: nil)
}

@Suite(.serialized)
@MainActor
struct NowPlayingArtworkTests {
    private func temporaryCacheRoot() -> URL {
        URL.temporaryDirectory.appending(path: "now-playing-artwork-\(UUID().uuidString)")
    }

    @Test
    func artworkIsPublishedThroughTheAuthenticatedPipelineAndItsCache() async throws {
        let host = SiloStubHost([
            SiloStubResponse(
                status: 200, headers: ["Content-Type": "image/png"],
                body: makeRasterPNG(width: 4, height: 2))
        ])
        let root = temporaryCacheRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics(), cacheRoot: root)
        let center = TestNowPlayingInfoCenter()
        let player = PlayerNowPlaying(center: center, artworkPipeline: pipeline)
        let server = ArtworkServerContext(
            baseURL: host.baseURL, accessToken: "token",
            profileID: "profile-1", profileToken: "profile-token")
        let request = ArtworkImageRequest(
            rawURL: "/api/v2/artwork/local/poster.webp?exp=1&sig=secret",
            kind: .poster, mediaID: "movie:heat", server: server)

        player.start(title: "Heat", subtitle: "1995", duration: 600, artwork: request)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Heat")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyAlbumTitle] as? String == "1995")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double == 600)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyArtwork] == nil)

        await waitUntil { center.artwork != nil }
        let artwork = try #require(center.artwork)
        let image = try #require(artwork.image(at: CGSize(width: 120, height: 120)))
        #expect(image.size == CGSize(width: 4, height: 2))
        #expect(artwork.bounds.size == CGSize(width: 4, height: 2))

        let captured = try #require(host.captured.first)
        #expect(captured.url.path == "/api/v2/artwork/local/poster.webp")
        #expect(captured.header("Authorization") == "Bearer token")
        #expect(captured.header("X-Profile-Id") == "profile-1")
        #expect(captured.header("X-Profile-Token") == "profile-token")

        let cached = try await pipeline.load(request)
        #expect(cached.cache == .memoryHit)
        #expect(host.captured.count == 1)
    }

    @Test
    func itemChangesReplaceClearAndKeepArtworkThroughTransportUpdates() async throws {
        let center = TestNowPlayingInfoCenter()
        let loader = ScriptedArtworkLoader()
        let player = PlayerNowPlaying(center: center) { try await loader.load($0) }
        let firstKey = "https://example.test/first.png"
        let secondKey = "https://example.test/second.png"

        player.start(
            title: "First", subtitle: "S1E1", duration: 100,
            artwork: artworkRequest(firstKey))
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "First")
        #expect(center.artwork == nil)
        await waitUntil { loader.hasStarted(firstKey) }
        loader.complete(
            firstKey, data: makeRasterPNG(width: 4, height: 2), pixelWidth: 4, pixelHeight: 2)
        await waitUntil { center.artwork != nil }
        #expect(center.artworkImage()?.size == CGSize(width: 4, height: 2))

        player.update(positionSeconds: 42, isPlaying: false)
        #expect(center.playbackState == .paused)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "First")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyAlbumTitle] as? String == "S1E1")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double == 100)
        #expect(center.nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 42)
        #expect(center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyArtwork] != nil)

        player.update(positionSeconds: 43, isPlaying: true, rate: 2)
        #expect(center.playbackState == .playing)
        #expect(center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 2)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyArtwork] != nil)

        player.start(
            title: "Second", subtitle: nil, duration: 120,
            artwork: artworkRequest(secondKey, kind: .backdrop))
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Second")
        #expect(center.artwork == nil)
        await waitUntil { loader.hasStarted(secondKey) }
        loader.complete(
            secondKey, data: makeRasterPNG(width: 2, height: 4), pixelWidth: 2, pixelHeight: 4)
        await waitUntil { center.artwork != nil }
        #expect(center.artworkImage()?.size == CGSize(width: 2, height: 4))

        player.start(title: "Third", subtitle: nil, duration: 140, artwork: nil)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Third")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double == 140)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyArtwork] == nil)
    }

    @Test
    func aSlowEarlierArtworkCannotOverwriteTheNewerItemsArtwork() async throws {
        let center = TestNowPlayingInfoCenter()
        let loader = ScriptedArtworkLoader()
        let player = PlayerNowPlaying(center: center) { try await loader.load($0) }
        let firstKey = "https://example.test/slow-first.png"
        let secondKey = "https://example.test/fast-second.png"

        player.start(title: "First", subtitle: nil, duration: 100,
                     artwork: artworkRequest(firstKey))
        await waitUntil { loader.hasStarted(firstKey) }
        player.start(title: "Second", subtitle: nil, duration: 120,
                     artwork: artworkRequest(secondKey))
        #expect(center.artwork == nil)
        await waitUntil { loader.hasStarted(secondKey) }

        loader.complete(
            secondKey, data: makeRasterPNG(width: 2, height: 4), pixelWidth: 2, pixelHeight: 4)
        await waitUntil { center.artwork != nil }
        loader.complete(
            firstKey, data: makeRasterPNG(width: 4, height: 2), pixelWidth: 4, pixelHeight: 2)
        try? await Task.sleep(for: .milliseconds(25))

        #expect(center.artworkImage()?.size == CGSize(width: 2, height: 4))
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Second")
    }

    @Test
    func stoppingAndSelectingAnItemWithoutArtworkClearAndIgnorePendingLoads() async throws {
        let center = TestNowPlayingInfoCenter()
        let loader = ScriptedArtworkLoader()
        let player = PlayerNowPlaying(center: center) { try await loader.load($0) }
        let firstKey = "https://example.test/stopped.png"
        let secondKey = "https://example.test/cleared.png"

        player.start(title: "First", subtitle: nil, duration: 100,
                     artwork: artworkRequest(firstKey))
        await waitUntil { loader.hasStarted(firstKey) }
        player.stop()
        #expect(center.nowPlayingInfo == nil)
        #expect(center.playbackState == .stopped)
        loader.complete(
            firstKey, data: makeRasterPNG(width: 4, height: 2), pixelWidth: 4, pixelHeight: 2)
        try? await Task.sleep(for: .milliseconds(25))
        #expect(center.nowPlayingInfo == nil)

        player.start(title: "Second", subtitle: nil, duration: 120,
                     artwork: artworkRequest(secondKey))
        await waitUntil { loader.hasStarted(secondKey) }
        player.start(title: "Third", subtitle: nil, duration: 140, artwork: nil)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Third")
        #expect(center.artwork == nil)
        loader.complete(
            secondKey, data: makeRasterPNG(width: 2, height: 4), pixelWidth: 2, pixelHeight: 4)
        try? await Task.sleep(for: .milliseconds(25))
        #expect(center.artwork == nil)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Third")
    }

    @Test
    func invalidImageDataAndFailedRequestsLeaveMetadataIntactWithoutArtwork() async throws {
        let center = TestNowPlayingInfoCenter()
        let loader = ScriptedArtworkLoader()
        let player = PlayerNowPlaying(center: center) { try await loader.load($0) }
        let invalidKey = "https://example.test/invalid.png"
        let failedKey = "https://example.test/failed.png"

        player.start(title: "Invalid", subtitle: "1995", duration: 90,
                     artwork: artworkRequest(invalidKey))
        await waitUntil { loader.hasStarted(invalidKey) }
        loader.complete(
            invalidKey, data: Data("not an image".utf8), pixelWidth: 4, pixelHeight: 2)
        try? await Task.sleep(for: .milliseconds(25))
        #expect(center.artwork == nil)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Invalid")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double == 90)

        player.start(title: "Unavailable", subtitle: nil, duration: 120,
                     artwork: artworkRequest(failedKey))
        await waitUntil { loader.hasStarted(failedKey) }
        loader.fail(failedKey, error: URLError(.notConnectedToInternet))
        try? await Task.sleep(for: .milliseconds(25))
        #expect(center.artwork == nil)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Unavailable")
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double == 120)
    }

    @Test
    func catalogDetailFallbackFetchesWithCredentialsAndResolvesArtwork() async throws {
        let host = SiloStubHost([
            .json(200, """
            {"content_id":"movie:1","type":"movie","title":"Heat",
             "poster_url":"/api/v2/artwork/local/poster.webp?exp=1&sig=secret",
             "backdrop_url":"/api/v2/artwork/local/backdrop.webp"}
            """),
            .json(200, """
            {"content_id":"movie:1","type":"movie","title":"Heat",
             "backdrop_url":"/api/v2/artwork/local/backdrop.webp"}
            """),
            .json(200, #"{"content_id":"movie:1","type":"movie","title":"Heat"}"#),
            .json(200, """
            {"content_id":"movie:1","type":"movie","title":"Heat",
             "poster_url":"https://cdn.example/poster.jpg"}
            """)
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session())
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token",
            profileID: "profile-1", profileToken: "profile-token")

        let poster = await client.nowPlayingArtworkFallback(itemID: "movie:1", scope: scope)
        let posterURL = try #require(
            URL(string: "\(host.baseURL.absoluteString)/api/v2/artwork/local/poster.webp?exp=1&sig=secret"))
        #expect(poster == PlaybackArtwork(url: posterURL, kind: .poster))
        let first = try #require(host.captured.first)
        #expect(first.url.path == "/api/v2/catalog/items/movie:1")
        #expect(first.header("Authorization") == "Bearer token")
        #expect(first.header("X-Profile-Id") == "profile-1")
        #expect(first.header("X-Profile-Token") == "profile-token")

        let backdrop = await client.nowPlayingArtworkFallback(itemID: "movie:1", scope: scope)
        let backdropURL = try #require(
            URL(string: "\(host.baseURL.absoluteString)/api/v2/artwork/local/backdrop.webp"))
        #expect(backdrop == PlaybackArtwork(url: backdropURL, kind: .backdrop))

        let none = await client.nowPlayingArtworkFallback(itemID: "movie:1", scope: scope)
        #expect(none == nil)

        let absolute = await client.nowPlayingArtworkFallback(itemID: "movie:1", scope: scope)
        #expect(absolute?.url.absoluteString == "https://cdn.example/poster.jpg")
        #expect(absolute?.kind == .poster)
    }
}
