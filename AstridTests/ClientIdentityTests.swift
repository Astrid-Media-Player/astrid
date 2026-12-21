//
//  ClientIdentityTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// What Astrid tells the server it is.
///
/// The server groups playback by client name, platform and version in its admin
/// insights, and the device platform is explicitly never derived from the user
/// agent — so these have to be sent, not hoped for.
struct ClientIdentityTests {
    @Test
    func theCommonIdentityNamesAstridEveryTime() {
        var request = URLRequest(url: URL(string: "http://10.10.0.2:8090/api/v2/libraries")!)
        SiloClientIdentity.apply(to: &request)

        #expect(request.value(forHTTPHeaderField: "X-Silo-Client") == "Astrid")
        #expect(request.value(forHTTPHeaderField: "X-Silo-Client-Version")?.isEmpty == false)
        #expect(request.value(forHTTPHeaderField: "X-Silo-Client-Build")?.isEmpty == false)
        #expect(request.value(forHTTPHeaderField: "X-Silo-Client-Channel") == "direct")
    }

    /// The default URLSession user agent names no app. This one does.
    @Test
    func theUserAgentNamesAstridRatherThanTheRuntime() throws {
        var request = URLRequest(url: URL(string: "http://10.10.0.2:8090/")!)
        SiloClientIdentity.apply(to: &request)

        let agent = try #require(request.value(forHTTPHeaderField: "User-Agent"))
        #expect(agent.hasPrefix("Astrid/"))
        #expect(agent.contains("macOS"))
    }

    /// Astrid is a Mac app: it is offered what a desktop client is offered, and
    /// not the sections an administrator limited to the website.
    @Test
    func theFamilyIsDesktopAndNeverWeb() {
        #expect(SiloClientIdentity.family == "desktop")
        #expect(SiloClientIdentity.family != "web")
    }

    /// What a real request from the home client carries, read at the wire.
    @Test
    func aHomeRequestCarriesTheIdentity() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.get(
                URL(string: "http://10.10.0.2:8090/api/v2/libraries")!,
                scope: scope,
                decoding: LibraryList.self
            )
        }
        let request = try #require(sent)
        #expect(request.value(forHTTPHeaderField: "X-Silo-Client") == "Astrid")
        #expect(request.value(forHTTPHeaderField: "X-Silo-Client-Family") == "desktop")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Astrid/") == true)
    }
}

/// Requests caught by `WireRecorder` since the last capture started. Protected
/// by a lock so a test may be nonisolated and record from URLSession's thread.
final class WireRecorderLog: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []

    func append(_ request: URLRequest) {
        lock.lock()
        defer { lock.unlock() }
        requests.append(request)
    }

    func first() -> URLRequest? {
        lock.lock()
        defer { lock.unlock() }
        return requests.first
    }
}

/// Catches requests instead of sending them.
final class WireRecorder: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var isRecording = false
    nonisolated(unsafe) static var log = WireRecorderLog()

    override static func canInit(with request: URLRequest) -> Bool { isRecording }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.log.append(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"items": []}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WireRecorder.self]
        return URLSession(configuration: configuration)
    }

    /// Runs one read with the recorder installed, and returns the request it saw.
    static func capture(
        _ body: (ProfileScope) async -> Void
    ) async throws -> URLRequest? {
        isRecording = true
        log = WireRecorderLog()
        defer { isRecording = false }
        let scope = ProfileScope(
            baseURL: URL(string: "http://10.10.0.2:8090")!,
            accessToken: "token", profileID: "p-owner", profileToken: nil
        )
        await body(scope)
        return log.first()
    }
}
