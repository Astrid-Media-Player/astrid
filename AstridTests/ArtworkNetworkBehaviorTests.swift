//
//  ArtworkNetworkBehaviorTests.swift
//  AstridTests
//
//  Request cancellation, redirect security and redirect diagnostics for the
//  shared image pipeline.
//

import Foundation
import Testing

@testable import Astrid

private final class ArtworkSlowProtocol: URLProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var work: DispatchWorkItem?

    override static func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "slow-artwork.test"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isCancelled, let url = self.request.url else { return }
            guard let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "image/png"]) else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: ArtworkTestFixtures.png)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        lock.lock()
        work = item
        lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    override func stopLoading() {
        lock.lock()
        cancelled = true
        let item = work
        lock.unlock()
        item?.cancel()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private func artworkTestURL(_ string: String) -> URL {
    guard let url = URL(string: string) else { fatalError("Invalid test URL: \(string)") }
    return url
}

struct ArtworkNetworkBehaviorTests {
    @Test
    func cancellingALoadCancelsTheRequestAndRecordsCancellation() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ArtworkSlowProtocol.self]
        let session = URLSession(configuration: configuration)
        let root = URL.temporaryDirectory.appending(path: "artwork-cancel-\(UUID().uuidString)")
        defer {
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = ArtworkImagePipeline(
            session: session, diagnostics: diagnostics, cacheRoot: root)
        let request = ArtworkImageRequest(
            rawURL: "http://slow-artwork.test/api/v2/artwork/local/a.webp?exp=1&sig=x",
            kind: .backdrop, mediaID: "movie:a",
            server: ArtworkServerContext(baseURL: artworkTestURL("http://slow-artwork.test")))
        let task = Task { try await pipeline.load(request) }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        await #expect(throws: ArtworkImageError.cancelled) {
            _ = try await task.value
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .transportFailure)
        #expect(record.artwork?.error == "cancelled")
        #expect(record.artwork?.dispatched == true)
        #expect(record.artwork?.completed == true)
    }

    @Test
    func redirectsOffServerStripSiloCredentialsAndRecordRedactedTarget() async throws {
        let storage = SiloStubHost([
            SiloStubResponse(
                status: 200, headers: ["Content-Type": "image/png"], body: ArtworkTestFixtures.png)
        ])
        let storageURL = "https://\(storage.host)/bucket/a.webp?X-Amz-Signature=secret-redirect"
        let source = SiloStubHost([
            SiloStubResponse(status: 302, headers: ["Location": storageURL])
        ])
        let root = URL.temporaryDirectory.appending(path: "artwork-redirect-cross-\(UUID().uuidString)")
        defer {
            source.tearDown()
            storage.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: diagnostics, cacheRoot: root)
        let server = ArtworkServerContext(
            baseURL: source.baseURL, accessToken: "tok", profileID: "p-owner",
            profileToken: "pvt")
        let image = try await pipeline.load(ArtworkImageRequest(
            rawURL: "/api/v2/artwork/local/a.webp?exp=1&sig=first",
            kind: .poster, mediaID: "movie:a", server: server))
        #expect(image.mimeType == "image/png")
        #expect(source.captured.count == 1)
        #expect(source.captured.first?.header("Authorization") == "Bearer tok")
        let target = try #require(storage.captured.first)
        #expect(target.url.absoluteString == storageURL)
        #expect(target.header("Authorization") == nil)
        #expect(target.header("X-Profile-Id") == nil)
        #expect(target.header("X-Profile-Token") == nil)
        #expect(target.header("X-Silo-Client") == nil)
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.artwork?.redirects?.count == 1)
        #expect(record.artwork?.redirects?.first?.contains("secret-redirect") == false)
        #expect(record.artwork?.redirects?.first?.contains("X-Amz-Signature=<redacted>") == true)
    }

    @Test
    func downgradeToHTTPAndNonHTTPSRedirectTargetsAreRefused() async throws {
        let downgradeHost = SiloStubHost([
            SiloStubResponse(status: 302, headers: [
                "Location": "http://insecure-redirect.test/api/v2/artwork/a.webp"
            ])
        ])
        let fileHost = SiloStubHost([
            SiloStubResponse(status: 302, headers: ["Location": "file:///etc/passwd"])
        ])
        let root = URL.temporaryDirectory.appending(path: "artwork-redirect-refused-\(UUID().uuidString)")
        defer {
            downgradeHost.tearDown()
            fileHost.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(),
            diagnostics: SiloDiagnostics(), cacheRoot: root)
        let downgradeServer = ArtworkServerContext(
            baseURL: artworkTestURL("https://\(downgradeHost.host):8090"))
        await #expect(throws: ArtworkImageError.httpStatus(302)) {
            _ = try await pipeline.load(ArtworkImageRequest(
                rawURL: "/api/v2/artwork/local/a.webp?exp=1&sig=x",
                kind: .poster, mediaID: "movie:a", server: downgradeServer))
        }
        #expect(downgradeHost.captured.count == 1)

        let fileServer = ArtworkServerContext(baseURL: fileHost.baseURL)
        await #expect(throws: ArtworkImageError.httpStatus(302)) {
            _ = try await pipeline.load(ArtworkImageRequest(
                rawURL: "/api/v2/artwork/local/b.webp?exp=1&sig=x",
                kind: .backdrop, mediaID: "movie:b", server: fileServer))
        }
        #expect(fileHost.captured.count == 1)
    }

    @Test
    func sameServerRedirectsAreFollowedAndRecordedRedacted() async throws {
        let host = SiloStubHost([
            SiloStubResponse(status: 302, headers: [
                "Location": "/api/v2/artwork/final.webp?exp=2&sig=secret-final"
            ]),
            SiloStubResponse(
                status: 200, headers: ["Content-Type": "image/png"], body: ArtworkTestFixtures.png)
        ])
        let root = URL.temporaryDirectory.appending(path: "artwork-redirect-\(UUID().uuidString)")
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: diagnostics, cacheRoot: root)
        let server = ArtworkServerContext(
            baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner")
        let image = try await pipeline.load(ArtworkImageRequest(
            rawURL: "/api/v2/artwork/local/a.webp?exp=1&sig=first",
            kind: .poster, mediaID: "movie:a", server: server))
        #expect(image.mimeType == "image/png")
        #expect(host.captured.count == 2)
        #expect(host.captured.last?.url.path() == "/api/v2/artwork/final.webp")
        #expect(host.captured.last?.header("Authorization") == "Bearer tok")
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.artwork?.redirects?.count == 1)
        #expect(record.artwork?.redirects?.first?.contains("secret-final") == false)
        #expect(record.artwork?.redirects?.first?.contains("sig=<redacted>") == true)
    }

}
