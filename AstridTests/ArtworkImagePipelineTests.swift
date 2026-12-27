//
//  ArtworkImagePipelineTests.swift
//  AstridTests
//
//  Regression coverage for the shared image delivery pipeline: URL shapes,
//  credentials scoped to the acting server, redirects, cache isolation,
//  deduplication and the artwork diagnostics record.
//

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Astrid

enum ArtworkTestFixtures {
    static func raster(_ type: UTType, red: CGFloat = 1, green: CGFloat = 0) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            fatalError("Could not create a test image context")
        }
        context.setFillColor(CGColor(red: red, green: green, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        guard let image = context.makeImage() else {
            fatalError("Could not create a test image")
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, type.identifier as CFString, 1, nil) else {
            fatalError("Could not create a test image destination")
        }
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static let png = raster(.png)
    static let jpeg = raster(.jpeg, red: 0, green: 1)

    static func imageResponse(
        _ data: Data, type: String = "image/png", status: Int = 200
    ) -> SiloStubResponse {
        SiloStubResponse(status: status, headers: ["Content-Type": type], body: data)
    }

    static let webpBase64 = """
    UklGRqgFAABXRUJQVlA4IJwFAADQHQCdASp4ALQAPpFInkulpCKnoxcZSPASCWUIwiaRMKD8t+WDZUo2f9V6sGiJUGEWa3Aa5Ftu
    g133/+o8aFsN8a+Lzi8Z+dEPGZD9J/oN59Rx+AACx5so4C86wiRvK4DzyL/Ne+Ux+skIBisUO/SHC5iRKvpFT5Xyqu4Ke8YUmrum
    sUTmSiuxc6s2CCRbmb1YcbxeSTKhtjJBZFEd7qsmW5RuynjudL/rN5O0ia5JEKJuOZncMZQPgqlLqthb0VATF2jhRoBdH18OljDQ
    EelGdxPWTleGXfsyCzMPiSvMd8jxU7BkokX1W1tn83JJ7/LYoV//8QQAAP7+EvEI65hkOGqtiiqdpYM+CggZyl2asP0rfJ8X4p3k
    oVyRCdfSwRvnA6HLxvH1c8EPN2h2yAqN33DTuRcSVC2qq6AuXrg7b1x3ZnK4+W2WAe2upMjyE5mHXp6H4aQPUQUcFBnyOwmPXY2X
    IZGQ5VcSY8jZ2FdRce5IyBq40elrt05EjKOurpRoOuueYNHYVpnYz+XHuQizYCzCGnI1lkf7Tk95ySTrADh2ayCkiRkmDmUhxLWk
    DRm7Lwr06mm231CmnvDHNfhSZivIRAffyRXq7dEwAt3RqIevLC0DfdbtMsZVVqfS8rGR1w7Zcvf/Uba1pzSo1Kxfq+Ow9F3ZHcUX
    nlrw8N6zzMcQV7jdItDVxfPH9JUpei+R/cAScsbt/RFxZBzpvtH0wVXZk8h6HZfyAqYpSpGqXCQ7OzftUbY56cDA8hyQ9nfiSERg
    Wy4J07KPU57zWtN+Achz4T//nMbXRSxCYAEGuKSgD+jryjvJN/8Y1HVVVNFTpInXDpS44m4q99zDcjBGDmEB7W3klrto08kcgZ44
    izki8Sdh8SgzZkXqOIO3duoGhCGf1/Y3+V8pNEZSw1CEVMxBr35de6fk7wsvhh0mbqLwdOgvC1VIgSqnm8zEKO12ZfXZs/BUi1z0
    wQKhbWFsERotreTFkHe30c6tukKrc+kFyUoWmUFL91o30j3TkvSpOuAb4cGAobt8PA6TiW5XFzj6TW8enSpUeeEjqa1zXjUu8nEq
    n59pKdRqNcLU+mkUVxWm/8n5FHftIQWYYoYUZTRrB6qwbgAFFurOXvS7rchy9k7b66xFVbQYGQS2GjxAsTBAejp+wXgZj3WKhhjJ
    oXM2vVStSeZLk1Lk4LMYYN5viVp6ODqcUN2tcdQS89sY2pv3SzJ2MacoxOZHHyfglswWXOPczpaXXVM53TlqgPOmBALvZ13HW5jo
    Be+UaeNacjEyKVB8yn2OwTnLkzTE3t4nj9bfuovXXBTtdt1RJX+nsVRUIxniXoE7j3kmJdgsvW7zOrV4kIniFlwql6tR67lBoy8c
    5QMOYzO9+kxXo2sijdnULslXv42/jaXT7fGM7NyFEUCFim5MrXY0gzVjvJYb/v+3R3MWu0/+2hhaist7GX8wpyv1B92AMcRdcMzB
    xNfmsJdq539lzePvY229Rlg7ehf6nH+tA1RvUYppv+25+tWoLgmaXcuouyn/OxsOE4eSW/xfM/GIeMlDU3tr7NN8qAAikCaL5ZUE
    I3OJYGnurZz8Qw6/GE8elyWt4Ib8av4zfZSJfdhSlOO8nbPEXNrq4kEFl//2GZqC++HTqKgGU3MumkescsYil/NJ2MNmnbDwCll3
    TbNxVUxl+HfVpS6l9hQxksdxtR4O/dndm/JndMIxT3wsW35cwy6C1fU6JUgUn4ym2fT6z19sVN5xr/Di9YICZUGzLKXytsDylDGS
    eOItUWzNhHKPpmrPz/kny8FTgDnTZ+Xuk/iuWQLeFnAD3Ztc10oxn+aYSh6OHkd787DGNycBrMyrXx+7tIbi9Lt4xJgXKn+ACqgR
    uhS31u+pSCXHKERfrGOlEPhkiHRQALjMyRUqOkAAAA==
    """.replacingOccurrences(of: "\n", with: "")

    static let webp: Data = {
        guard let data = Data(base64Encoded: webpBase64) else {
            fatalError("The WebP fixture is not valid base64")
        }
        return data
    }()
}

struct ArtworkImagePipelineTests {
    @Test
    func theDiskCacheDropsItsOldestCopiesPastTheLimit() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appending(path: "server/old.image")
        let recent = root.appending(path: "server/recent.image")
        try FileManager.default.createDirectory(
            at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        for (url, age) in [(old, 1000.0), (recent, 10)] {
            try Data(count: 6000).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        let host = SiloStubHost([imageResponse(ArtworkTestFixtures.png)])
        defer { host.tearDown() }
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), cacheRoot: root, diskLimitBytes: 10_000)
        _ = try await pipeline.load(ArtworkImageRequest(
            url: host.baseURL.appending(path: "poster.png"), server: ArtworkServerContext(baseURL: host.baseURL)))
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
        #expect(try #require(await pipeline.diskBytes) <= 10_000)
    }

    private func imageResponse(
        _ data: Data, type: String = "image/png", status: Int = 200
    ) -> SiloStubResponse {
        SiloStubResponse(status: status, headers: ["Content-Type": type], body: data)
    }

    private func makePipeline(
        diagnostics: SiloDiagnostics, root: URL
    ) -> ArtworkImagePipeline {
        ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: diagnostics, cacheRoot: root)
    }

    private func tempRoot() -> URL {
        URL.temporaryDirectory.appending(path: "artwork-tests-\(UUID().uuidString)")
    }

    @Test
    func absoluteS3PresignedArtworkIsRequestedVerbatimWithoutSiloCredentials() async throws {
        let serverHost = SiloStubHost([])
        let storage = SiloStubHost([imageResponse(ArtworkTestFixtures.png)])
        let root = tempRoot()
        defer {
            serverHost.tearDown()
            storage.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = makePipeline(diagnostics: diagnostics, root: root)
        let raw = "https://\(storage.host)/silo-server/public_data/movies/heat/poster/w500.rev.webp"
            + "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Date=20261221T000000Z"
            + "&X-Amz-Credential=AKIASECRET%2F20261221%2Fus-east-1%2Fs3%2Faws4_request"
            + "&X-Amz-Expires=273600&X-Amz-Signature=sig-secret"
        let server = ArtworkServerContext(
            baseURL: serverHost.baseURL, accessToken: "tok-server",
            profileID: "p-owner", profileToken: "pvt-server")
        let image = try await pipeline.load(ArtworkImageRequest(
            rawURL: raw, kind: .poster, mediaID: "movie:heat", server: server))
        #expect(image.mimeType == "image/png")
        #expect(image.data == ArtworkTestFixtures.png)
        #expect(image.pixelWidth == 2 && image.pixelHeight == 2)
        let request = try #require(storage.captured.first)
        #expect(request.url.absoluteString == raw)
        #expect(request.header("Authorization") == nil)
        #expect(request.header("X-Profile-Id") == nil)
        #expect(request.header("X-Profile-Token") == nil)
        #expect(request.header("X-Silo-Client") == nil)
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .success)
        #expect(record.artwork?.kind == "poster")
        #expect(record.artwork?.mediaID == "movie:heat")
        #expect(record.artwork?.resolvedURL?.contains("X-Amz-Signature=<redacted>") == true)
        #expect(record.artwork?.resolvedURL?.contains("sig-secret") == false)
        #expect(record.artwork?.resolvedURL?.contains("AKIASECRET") == false)
        #expect(record.artwork?.cache == "miss")
        #expect(record.artwork?.dispatched == true)
        #expect(record.artwork?.completed == true)
    }

    @Test
    func relativeSignedArtworkUsesReverseProxyPrefixAndSameServerCredentials() async throws {
        let host = SiloStubHost([ArtworkTestFixtures.imageResponse(ArtworkTestFixtures.png)])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = makePipeline(diagnostics: diagnostics, root: root)
        let proxied = try #require(URL(string: "http://\(host.host):8090/silo"))
        let server = ArtworkServerContext(
            baseURL: proxied,
            accessToken: "tok", profileID: "p-owner", profileToken: "pvt")
        let raw = "/api/v2/artwork/local/movies/heat/poster/w500.rev.webp?exp=1&sig=abc"
        let image = try await pipeline.load(ArtworkImageRequest(
            rawURL: raw, kind: .poster, mediaID: "movie:heat", server: server))
        #expect(image.data == ArtworkTestFixtures.png)
        let request = try #require(host.captured.first)
        #expect(request.url.absoluteString.contains("/silo/api/v2/artwork/local/movies/heat/poster/w500.rev.webp?exp=1&sig=abc"))
        #expect(request.header("Authorization") == "Bearer tok")
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("X-Profile-Token") == "pvt")
        #expect(request.header("X-Silo-Client") == "Astrid")
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.artwork?.serverOrigin == "http://\(host.host):8090/silo")
        #expect(record.artwork?.originalURL == "/api/v2/artwork/local/movies/heat/poster/w500.rev.webp?exp=1&sig=<redacted>")
        #expect(record.artwork?.resolvedURL
            == "http://\(host.host):8090/silo/api/v2/artwork/local/movies/heat/poster/w500.rev.webp?exp=1&sig=<redacted>")
    }

    @Test
    func profileAvatarsAndPresetAvatarsUseThePipeline() async throws {
        let host = SiloStubHost([
            imageResponse(ArtworkTestFixtures.png),
            imageResponse(ArtworkTestFixtures.webp, type: "image/webp")
        ])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = makePipeline(diagnostics: SiloDiagnostics(), root: root)
        let server = ArtworkServerContext(baseURL: host.baseURL, accessToken: "tok")
        let avatar = try await pipeline.load(ArtworkImageRequest(
            rawURL: "/profile-avatars/farm-cow.png", kind: .presetAvatar, mediaID: "farm-cow",
            server: server))
        #expect(avatar.mimeType == "image/png")
        let uploaded = try await pipeline.load(ArtworkImageRequest(
            rawURL: "/profile-avatars/7/p/abc/w256.webp?exp=1&sig=s",
            kind: .profilePhoto, mediaID: "7", server: server))
        #expect(uploaded.mimeType == "image/webp")
        #expect(host.captured[0].url.path() == "/profile-avatars/farm-cow.png")
        #expect(host.captured[1].url.query() == "exp=1&sig=s")
    }

    @Test
    func pluginAssetsAndImageKindsResolveAndDecode() async throws {
        let host = SiloStubHost([
            imageResponse(ArtworkTestFixtures.png),
            imageResponse(ArtworkTestFixtures.jpeg, type: "image/jpeg"),
            imageResponse(ArtworkTestFixtures.webp, type: "image/webp")
        ])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = makePipeline(diagnostics: SiloDiagnostics(), root: root)
        let server = ArtworkServerContext(baseURL: host.baseURL, accessToken: "tok")
        let plugin = try await pipeline.load(ArtworkImageRequest(
            rawURL: "/api/v2/plugin-content/plugin-assets/4/icon.png",
            kind: .pluginAsset, mediaID: "4", server: server))
        #expect(plugin.mimeType == "image/png")
        let backdrop = try await pipeline.load(ArtworkImageRequest(
            rawURL: "/api/v2/artwork/local/movies/heat/backdrop/original.jpg?exp=1&sig=b",
            kind: .backdrop, mediaID: "movie:heat", server: server))
        #expect(backdrop.mimeType == "image/jpeg")
        let still = try await pipeline.load(ArtworkImageRequest(
            rawURL: "/api/v2/artwork/local/tv/severance/s01e01/still/w1280.webp?exp=1&sig=c",
            kind: .still, mediaID: "episode:severance-s01e01", server: server))
        #expect(still.mimeType == "image/webp")
        #expect(host.captured[0].url.path() == "/api/v2/plugin-content/plugin-assets/4/icon.png")
    }

    @Test
    func http401_403_404RecordHttpFailures() async throws {
        let host = SiloStubHost([
            SiloStubResponse(status: 401),
            SiloStubResponse(status: 403),
            SiloStubResponse(status: 404)
        ])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = makePipeline(diagnostics: diagnostics, root: root)
        let server = ArtworkServerContext(baseURL: host.baseURL)
        for status in [401, 403, 404] {
            await #expect(throws: ArtworkImageError.httpStatus(status)) {
                _ = try await pipeline.load(ArtworkImageRequest(
                    rawURL: "/api/v2/artwork/local/a.webp?exp=1&sig=x",
                    kind: .poster, mediaID: "movie:a", server: server))
            }
            let record = try #require(diagnostics.snapshot().last)
            #expect(record.kind == .httpFailure)
            #expect(record.httpStatus == status)
            #expect(record.artwork?.error == "http_\(status)")
            #expect(record.artwork?.dispatched == true)
            #expect(record.artwork?.completed == true)
        }
        #expect(host.captured.count == 3)
    }

    @Test
    func expiredSignature404IsAFailureNotACachedEmptyImage() async throws {
        let host = SiloStubHost([SiloStubResponse(status: 404)])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = makePipeline(diagnostics: SiloDiagnostics(), root: root)
        let server = ArtworkServerContext(baseURL: host.baseURL)
        let request = ArtworkImageRequest(
            rawURL: "/api/v2/artwork/local/movies/heat/poster/w500.webp?exp=1&sig=expired",
            kind: .poster, mediaID: "movie:heat", server: server)
        await #expect(throws: ArtworkImageError.httpStatus(404)) {
            _ = try await pipeline.load(request)
        }
        #expect(host.captured.count == 1)
    }

    @Test
    func invalidImageBytesRecordADecodingFailure() async throws {
        let host = SiloStubHost([imageResponse(Data("not an image".utf8), type: "image/png")])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = makePipeline(diagnostics: diagnostics, root: root)
        await #expect(throws: ArtworkImageError.decodingFailed) {
            _ = try await pipeline.load(ArtworkImageRequest(
                rawURL: "/api/v2/artwork/local/a.png?exp=1&sig=x",
                kind: .backdrop, mediaID: "movie:a",
                server: ArtworkServerContext(baseURL: host.baseURL)))
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .decodingFailure)
        #expect(record.httpStatus == 200)
        #expect(record.artwork?.error == "decoding_failed")
        #expect(record.artwork?.mimeType == "image/png")
        #expect(record.artwork?.byteCount == 12)
    }

    @Test
    func cacheIsIsolatedBetweenServersInMemoryAndOnDisk() async throws {
        let serverA = SiloStubHost([imageResponse(ArtworkTestFixtures.png)])
        let serverB = SiloStubHost([imageResponse(ArtworkTestFixtures.jpeg, type: "image/jpeg")])
        let root = tempRoot()
        defer {
            serverA.tearDown()
            serverB.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = makePipeline(diagnostics: diagnostics, root: root)
        let raw = "/api/v2/artwork/local/movies/a/poster/w500.webp?exp=1&sig=same"
        let contextA = ArtworkServerContext(baseURL: serverA.baseURL)
        let contextB = ArtworkServerContext(baseURL: serverB.baseURL)
        let requestA = ArtworkImageRequest(rawURL: raw, kind: .poster, mediaID: "movie:a", server: contextA)
        let requestB = ArtworkImageRequest(rawURL: raw, kind: .poster, mediaID: "movie:a", server: contextB)

        let firstA = try await pipeline.load(requestA)
        let firstB = try await pipeline.load(requestB)
        #expect(firstA.data == ArtworkTestFixtures.png)
        #expect(firstB.data == ArtworkTestFixtures.jpeg)
        #expect(serverA.captured.count == 1)
        #expect(serverB.captured.count == 1)

        let secondA = try await pipeline.load(requestA)
        #expect(secondA.cache == .memoryHit)
        #expect(secondA.data == firstA.data)
        let hit = try #require(diagnostics.snapshot().last)
        #expect(hit.artwork?.cache == "memory_hit")
        #expect(hit.artwork?.dispatched == false)
        #expect(serverA.captured.count == 1)

        let diskDiagnostics = SiloDiagnostics()
        let reopened = makePipeline(diagnostics: diskDiagnostics, root: root)
        let fromDiskA = try await reopened.load(requestA)
        let fromDiskB = try await reopened.load(requestB)
        #expect(fromDiskA.cache == .diskHit)
        #expect(fromDiskB.cache == .diskHit)
        #expect(fromDiskA.data == firstA.data)
        #expect(fromDiskB.data == firstB.data)
        #expect(serverA.captured.count == 1)
        #expect(serverB.captured.count == 1)
        let diskRecord = try #require(diskDiagnostics.snapshot().last)
        #expect(diskRecord.artwork?.cache == "disk_hit")
        #expect(diskRecord.artwork?.serverOrigin == serverB.baseURL.absoluteString)
    }

    @Test
    func concurrentRequestsForTheSameURLShareOneFetch() async throws {
        let host = SiloStubHost([imageResponse(ArtworkTestFixtures.png)])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = makePipeline(diagnostics: SiloDiagnostics(), root: root)
        let request = ArtworkImageRequest(
            rawURL: "/api/v2/artwork/local/movies/a/poster/w500.webp?exp=1&sig=x",
            kind: .poster, mediaID: "movie:a",
            server: ArtworkServerContext(baseURL: host.baseURL))
        let images = try await withThrowingTaskGroup(of: ArtworkImageData.self) { group in
            for _ in 0..<8 {
                group.addTask { try await pipeline.load(request) }
            }
            var results: [ArtworkImageData] = []
            for try await image in group { results.append(image) }
            return results
        }
        #expect(images.count == 8)
        #expect(images.allSatisfy { $0.data == ArtworkTestFixtures.png })
        #expect(host.captured.count == 1)
    }

}

struct ArtworkDeliveryDiagnosticsTests {
    private func tempRoot() -> URL {
        URL.temporaryDirectory.appending(path: "artwork-tests-\(UUID().uuidString)")
    }

    @Test
    func invalidAndMissingArtworkFailBeforeDispatch() async throws {
        let host = SiloStubHost([])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: diagnostics, cacheRoot: root)
        let server = ArtworkServerContext(baseURL: host.baseURL)
        await #expect(throws: ArtworkImageError.resolution(.empty)) {
            _ = try await pipeline.load(ArtworkImageRequest(
                rawURL: nil, kind: .poster, mediaID: "movie:missing", server: server))
        }
        let missing = try #require(diagnostics.snapshot().last)
        #expect(missing.kind == .resolutionFailure)
        #expect(missing.artwork?.error == "empty_url")
        #expect(missing.artwork?.dispatched == false)
        await #expect(throws: ArtworkImageError.resolution(.invalidURL)) {
            _ = try await pipeline.load(ArtworkImageRequest(
                rawURL: "not a url", kind: .poster, mediaID: "movie:bad", server: server))
        }
        let invalid = try #require(diagnostics.snapshot().last)
        #expect(invalid.artwork?.error == "invalid_url")
        #expect(host.captured.isEmpty)
    }

    @Test
    func diagnosticsRedactTokensSignaturesCredentialsAndUserInfo() async throws {
        let host = SiloStubHost([ArtworkTestFixtures.imageResponse(ArtworkTestFixtures.png)])
        let root = tempRoot()
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: diagnostics, cacheRoot: root)
        let server = ArtworkServerContext(
            baseURL: host.baseURL, accessToken: "tok-secret",
            profileID: "p-owner", profileToken: "pvt-secret")
        let raw = "/api/v2/artwork/local/a.webp?exp=123&sig=signature-secret"
            + "&X-Amz-Credential=credential-secret&X-Amz-Signature=amz-secret"
            + "&X-Amz-Security-Token=session-secret&size=large"
        _ = try await pipeline.load(ArtworkImageRequest(
            rawURL: raw, kind: .poster, mediaID: "movie:secret-title", server: server))
        let record = try #require(diagnostics.snapshot().last)
        let report = diagnostics.copyableReport()
        let description = SiloDiagnostics.describe(record)
        for secret in [
            "tok-secret", "pvt-secret", "signature-secret", "credential-secret",
            "amz-secret", "session-secret"
        ] {
            #expect(!report.contains(secret))
            #expect(!description.contains(secret))
        }
        #expect(record.request.headers.isEmpty)
        #expect(record.artwork?.originalURL?.contains("<redacted>") == true)
        #expect(record.artwork?.originalURL?.contains("exp=123") == true)
        #expect(record.artwork?.originalURL?.contains("size=large") == true)
        #expect(record.artwork?.serverOrigin == host.baseURL.absoluteString)
        #expect(record.artwork?.kind == "poster")
        #expect(record.artwork?.mediaID == "movie:secret-title")
        #expect(report.contains("astrid.api-diagnostics.v1"))
    }

    @Test
    func diagnosticsRedactUserInfoFromURLs() {
        let redacted = SiloRedactor.redactedURL(
            "https://user:password@example.test/image.webp?exp=1&sig=secret#fragment-token")
        #expect(!redacted.contains("user"))
        #expect(!redacted.contains("password"))
        #expect(!redacted.contains("secret"))
        #expect(!redacted.contains("fragment-token"))
        #expect(redacted.contains("https://example.test/image.webp"))
        #expect(redacted.contains("exp=1"))
    }
}
