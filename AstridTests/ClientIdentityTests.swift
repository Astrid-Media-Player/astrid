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
        let request = try await WireRecorder.capture { client, scope in
            let libraries = try await client.libraries(scope)
            #expect(libraries.isEmpty)
        }
        #expect(request.header("X-Silo-Client") == "Astrid")
        let version = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        #expect(request.header("X-Silo-Client-Version") == version)
        #expect(request.header("X-Silo-Client-Build") == build)
        #expect(request.header("X-Silo-Client-Family") == "desktop")
        #expect(request.header("User-Agent")?.hasPrefix("Astrid/") == true)
    }

    @Test
    func overlappingCapturesReceiveOnlyTheirOwnRequests() async throws {
        let firstStarted = AsyncStream<Void>.makeStream()
        let secondFinished = AsyncStream<Void>.makeStream()
        async let first = WireRecorder.capture { client, scope in
            firstStarted.continuation.finish()
            var completion = secondFinished.stream.makeAsyncIterator()
            _ = await completion.next()
            _ = try await client.get(scope.baseURL.appending(path: "first"), scope: scope, decoding: LibraryList.self)
        }
        var start = firstStarted.stream.makeAsyncIterator()
        _ = await start.next()
        let second: SiloCapturedRequest
        do {
            defer { secondFinished.continuation.finish() }
            second = try await WireRecorder.capture { client, scope in
                _ = try await client.get(scope.baseURL.appending(path: "second"), scope: scope, decoding: LibraryList.self)
            }
        }

        let firstRequest = try await first
        #expect(firstRequest.url.path == "/first")
        #expect(second.url.path == "/second")
        #expect(firstRequest.url.host != second.url.host)
    }

    @Test
    func stubSessionRejectsAnUnregisteredDestination() async throws {
        let request = URLRequest(url: try #require(URL(string: "https://unregistered.invalid")))
        try #require(SiloStubProtocol.canInit(with: request))
        let session = SiloStubProtocol.session()
        defer { session.invalidateAndCancel() }
        do {
            _ = try await session.data(for: request)
            Issue.record("An unregistered destination received a response")
        } catch let error as URLError {
            #expect(error.code == .cannotFindHost)
        }
    }
}

enum WireRecorder {
    /// Observe one outgoing request in an isolated session. Callers that also
    /// check response semantics can supply a response for the endpoint.
    static func capture(
        response: SiloStubResponse = .json(200, #"{"items":[]}"#),
        _ body: (HomeClient, ProfileScope) async throws -> Void
    ) async throws -> SiloCapturedRequest {
        let host = SiloStubHost([response])
        let session = SiloStubProtocol.session()
        defer {
            session.invalidateAndCancel()
            host.tearDown()
        }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        try await body(HomeClient(session: session, diagnostics: SiloDiagnostics()), scope)
        let requests = host.captured
        try #require(requests.count == 1)
        return requests[0]
    }
}
