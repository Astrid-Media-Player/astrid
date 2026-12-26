//
//  DownloadRateLimitTransportTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

@Suite("Download rate limits on the wire")
struct DownloadRateLimitTransportTests {
    private func scope(_ host: SiloStubHost) -> ProfileScope {
        ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    @Test
    func createAndPrepareExposeTheServerRetryDelay() async throws {
        let problem = """
        {"type":"https://siloserver.org/docs/api/v2/problems/rate_limited",
         "title":"Rate limited","status":429,"detail":"Download limit reached",
         "instance":"urn:silo:request:1"}
        """
        var concurrent = SiloStubResponse.problem(429, problem)
        concurrent.headers["Retry-After"] = "30"
        var quota = SiloStubResponse.problem(429, problem)
        quota.headers["Retry-After"] = "3600"
        let host = SiloStubHost([concurrent, quota])
        defer { host.tearDown() }
        let scope = scope(host)
        let client = HomeClient(session: SiloStubProtocol.session())
        let body = DownloadCreateRequest(
            contentID: "movie:heat", episodeID: nil, mediaFileID: nil, quality: "original",
            series: nil, seasonNumber: nil, batchID: nil, expectedRevision: 0, expectedDownloadID: nil,
            caps: nil)

        await #expect(throws: DownloadRateLimit(seconds: 30)) {
            try await client.createDownloads(body, cursor: nil, scope: scope)
        }
        await #expect(throws: DownloadRateLimit(seconds: 3600)) {
            try await client.prepareDownload(id: "entry", scope: scope)
        }
        #expect(host.captured.map { $0.url.path } == ["/api/v2/downloads", "/api/v2/downloads/entry/prepare"])
    }

    @Test
    func interruptedTransferResumesAfterPlainTextRateLimit() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let partial = directory.appending(path: "media.partial")
        let interruption = SiloStubInterruption()
        let host = SiloStubHost([
            SiloStubResponse(
                status: 200, headers: ["Content-Type": "video/mp4", "Content-Length": "10", "ETag": "\"source\""],
                body: Data("0123".utf8), interruption: interruption),
            SiloStubResponse(
                status: 429, headers: ["Content-Type": "text/plain", "Retry-After": "3600"],
                body: Data("Download quota reached".utf8)),
            SiloStubResponse(
                status: 206, headers: ["Content-Range": "bytes 4-9/10", "Content-Length": "6", "ETag": "\"source\""],
                body: Data("456789".utf8))
        ])
        defer { host.tearDown() }
        let scope = scope(host)
        let client = DownloadFileClient(session: SiloStubProtocol.session())
        await #expect(throws: SiloAPIError.network(URLError(.networkConnectionLost))) {
            try await client.transfer(downloadID: "dl-1", scope: scope, partialURL: partial) { written, _ in
                if written == 4 { interruption.drop() }
            }
        }
        #expect(try Data(contentsOf: partial) == Data("0123".utf8))
        await #expect(throws: DownloadRateLimit(seconds: 3600)) {
            try await client.transfer(downloadID: "dl-1", scope: scope, partialURL: partial) { _, _ in }
        }
        #expect(try Data(contentsOf: partial) == Data("0123".utf8))
        let result = try await client.transfer(downloadID: "dl-1", scope: scope, partialURL: partial) { _, _ in }
        #expect(result.totalBytes == 10)
        #expect(try Data(contentsOf: partial) == Data("0123456789".utf8))
        let attempts = host.captured
        #expect(attempts.map { $0.header("Range") } == [nil, "bytes=4-", "bytes=4-"])
        #expect(attempts.map { $0.header("If-Range") } == [nil, "\"source\"", "\"source\""])
        #expect(attempts.allSatisfy { $0.header("X-Silo-Device-Id") == PlaybackDeviceIdentity.id })
    }
}
