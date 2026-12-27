//
//  SecurityRegressionTests.swift
//  AstridTests
//
//  Regression tests for the findings in docs/SECURITY-AUDIT.md. Each test names
//  the finding it covers.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private func testURL(_ string: String) -> URL {
    guard let url = URL(string: string) else { fatalError("Invalid test URL: \(string)") }
    return url
}

// MARK: - AST-01: credentials and redirects

struct RedirectCredentialTests {
    private func profileRequest(to host: SiloStubHost) -> URLRequest {
        var request = URLRequest(url: host.baseURL.appending(path: "api/v2/subtitles/upload"))
        request.httpMethod = "POST"
        request.httpBody = Data("subtitle".utf8)
        request.setValue("Bearer account", forHTTPHeaderField: "Authorization")
        request.setValue("pin-proof", forHTTPHeaderField: "X-Profile-Token")
        return request
    }

    @Test
    func apiRequestsAreNeverSentOnToARedirect() async throws {
        let foreign = SiloStubHost([.json(200, "{}")])
        let server = SiloStubHost([SiloStubResponse(status: 307, redirect: foreign.baseURL)])
        defer {
            foreign.tearDown()
            server.tearDown()
        }
        // The control: a plain session does hand the PIN proof to the target.
        let session = SiloStubProtocol.session()
        _ = try await session.data(for: profileRequest(to: server))
        #expect(foreign.captured.map { $0.header("X-Profile-Token") } == ["pin-proof"])

        let answer = try await SiloDiagnostics().send(
            profileRequest(to: server), session: session, context: .publicRequest(baseURL: server.baseURL))
        #expect(answer.status == 307)
        #expect(foreign.captured.count == 1)
    }

    @Test
    func theEventsSocketSessionRefusesRedirects() {
        #expect(WebSocketScanRealtimeClient().session.delegate is RedirectRefusal)
    }

    @Test
    func theSpeedTestDropsCredentialsWhenAProxyTakesOver() throws {
        var original = URLRequest(url: testURL("https://silo.test/api/v2/playback/bandwidth-probe"))
        for name in ["Authorization", "X-Profile-Id", "X-Profile-Token", "X-Silo-Device-Id"] {
            original.setValue("private", forHTTPHeaderField: name)
        }
        original.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        func redirected(to target: String) -> URLRequest? {
            var next = original
            next.url = testURL(target)
            return PlaybackAPIClient.redirectedProbe(next, from: original)
        }

        let proxy = try #require(redirected(to: "https://proxy.test/probe?token=short-lived"))
        #expect(proxy.url?.absoluteString == "https://proxy.test/probe?token=short-lived")
        #expect(proxy.allHTTPHeaderFields == ["Accept": "application/octet-stream"])
        let sameServer = try #require(redirected(to: "https://silo.test/api/v2/other"))
        #expect(sameServer.value(forHTTPHeaderField: "X-Profile-Token") == "private")
        #expect(redirected(to: "http://proxy.test/probe") == nil)
        #expect(redirected(to: "file:///etc/hosts") == nil)
    }
}

// MARK: - AST-02: numbers no integer can hold

struct UntrustedNumberTests {
    @Test
    func conversionSaturatesInsteadOfTrapping() {
        #expect(Int(saturating: 41.9) == 41)
        #expect(Int(saturating: -41.9) == -41)
        #expect(Int(saturating: 1e300) == .max)
        #expect(Int(saturating: -.infinity) == .min)
        #expect(Int(saturating: .nan) == 0)
        #expect(Int64(saturating: 9_223_372_036_854_775_808) == .max)
    }

    @Test(arguments: ["1e300", "-1e300", #""nan""#, #""inf""#])
    func playbackCapabilitiesSurviveOutOfRangeNumbers(_ number: String) throws {
        let body = #"{"allowed":true,"protocol_versions":[3],"bandwidth_probe_target_kbps":\#(number)}"#
        let capabilities = try PlaybackContractDecoder.decodeCapabilities(Data(body.utf8))
        #expect(capabilities.protocolVersions == [3])
        #expect(capabilities.bandwidthProbeTargetKbps == nil)
    }

    @Test @MainActor
    func screensFormatOutOfRangeDurations() {
        #expect(!PlayerControls.clock(1e300).isEmpty)
        #expect(!PlaybackResumePoint.timestamp(1e300).isEmpty)
        #expect(!PlayerModel.skipSecondsText(1e300).isEmpty)
        #expect(WebJSON.number(1e300).intValue == nil)
        #expect(WebJSON.number(1e300).numberText() != nil)
    }

    @Test(arguments: [1e300, -1e300, 9_223_372_036_854_775_808]) @MainActor
    func theBridgeRefusesOutOfRangeNumbers(_ number: Double) throws {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        defer { controller.stop() }
        let fields: [String: WebJSON] = ["value": .number(number)]
        #expect(throws: WebBridgeError.self) { try WebSessionController.intField(fields, "value") }
        #expect(throws: WebBridgeError.self) { try controller.optionalInt(fields, "value") }
        #expect(throws: WebBridgeError.self) {
            try WebSessionController.optionalInt(.number(number), field: "value")
        }
        #expect(WebSessionController.int(from: .number(number)) == nil)
    }
}

// MARK: - AST-03: response size

struct BoundedResponseTests {
    @Test(arguments: [true, false])
    func aBodyOverTheLimitIsRefused(_ declaresLength: Bool) async throws {
        let body = Data(repeating: 1, count: 4096)
        let host = SiloStubHost([SiloStubResponse(
            status: 200, headers: declaresLength ? ["Content-Length": "4096"] : [:], body: body)])
        defer { host.tearDown() }
        let session = SiloStubProtocol.session()
        let request = URLRequest(url: host.baseURL)

        let error = await #expect(throws: URLError.self) {
            _ = try await session.boundedData(for: request, maximumBytes: 4095)
        }
        #expect(error?.code == .dataLengthExceedsMaximum)
        let (received, _) = try await session.boundedData(for: request, maximumBytes: 4096)
        #expect(received == body)
    }

    @Test
    func cancellingTheCallerEndsTheRequest() async {
        let host = SiloStubHost([SiloStubResponse(
            status: 200, body: Data("partial".utf8), interruption: SiloStubInterruption())])
        defer { host.tearDown() }
        let request = URLRequest(url: host.baseURL)
        let session = SiloStubProtocol.session()
        let load = Task { try await session.boundedData(for: request, maximumBytes: 100) }
        await waitUntilAsync { !host.captured.isEmpty }
        load.cancel()
        let result = await load.result
        #expect(throws: URLError.self) { try result.get() }
    }

    @Test
    func anImageDeclaringTooManyPixelsIsNotDecoded() {
        #expect(ArtworkImageDecoder.hasDrawableSize(width: 7680, height: 4320))
        #expect(!ArtworkImageDecoder.hasDrawableSize(width: 60_000, height: 60_000))
        #expect(!ArtworkImageDecoder.hasDrawableSize(width: .max, height: 2))
    }
}

// MARK: - AST-04, AST-05: media and artwork addresses

struct UntrustedAddressTests {
    private func plan(streamURL: String) throws -> PlaybackPlan? {
        var root = try #require(
            JSONSerialization.jsonObject(with: PlaybackContractFixture.decision.data()) as? [String: Any])
        var plan = try #require(root["playback_plan"] as? [String: Any])
        var stream = try #require(plan["stream"] as? [String: Any])
        stream["url"] = streamURL
        plan["stream"] = stream
        root["playback_plan"] = plan
        return try PlaybackContractDecoder.decodeDecision(JSONSerialization.data(withJSONObject: root)).plan
    }

    @Test(arguments: [
        "file:///etc/hosts", "FILE:///etc/hosts", "concat:/etc/hosts|/etc/passwd", "rtsp://10.0.0.1/a",
        "smb://10.0.0.1/share/a.mkv", "data:text/plain,a"
    ])
    func aServerPlanCannotOpenLocalFilesOrOtherProtocols(_ url: String) {
        #expect(throws: PlaybackContractError.unsupportedMediaURL) { try plan(streamURL: url) }
    }

    @Test(arguments: ["/stream/s-1?st=a", "https://proxy.test/stream/s-1", "http://10.0.0.2:8090/stream/s-1"])
    func aServerPlanKeepsItsDocumentedAddresses(_ url: String) throws {
        #expect(try plan(streamURL: url)?.stream.url == url)
    }

    @Test
    func aSpeedTestAddressMustBeHTTP() {
        let base = testURL("https://silo.test")
        #expect(PlaybackAPIClient.resolveProbeURL("file:///etc/hosts", baseURL: base) == nil)
        #expect(PlaybackAPIClient.resolveProbeURL("https://proxy.test/probe", baseURL: base) != nil)
        #expect(PlaybackAPIClient.resolveProbeURL("/probe", baseURL: base) != nil)
    }

    @Test(arguments: [
        "https://host.test/silo/../other/a.png", "https://host.test/silo/%2e%2e/other/a.png",
        "https://host.test/silo/..%2Fother/a.png", "https://host.test/silo/..%5Cother/a.png"
    ])
    func artworkCredentialsStayInsideTheProxyPrefix(_ url: String) {
        #expect(!ArtworkURLResolver.isSameServer(testURL(url), as: testURL("https://host.test/silo")))
    }

    @Test
    func ordinaryArtworkNamesAreStillOnTheServer() {
        let base = testURL("https://host.test/silo")
        #expect(ArtworkURLResolver.isSameServer(testURL("https://host.test/silo/a..b/%2Ekey%2Fposter.png"), as: base))
    }

    @Test
    func anotherHostCannotSendArtworkCredentialsBackToTheServer() async throws {
        let server = SiloStubHost([
            SiloStubResponse(status: 200, headers: ["Content-Type": "image/png"], body: ArtworkTestFixtures.png)
        ])
        let provider = SiloStubHost([
            SiloStubResponse(status: 302, headers: ["Location": "\(server.baseURL.absoluteString)/api/v2/artwork/a.png"])
        ])
        let root = URL.temporaryDirectory.appending(path: "artwork-return-\(UUID().uuidString)")
        defer {
            server.tearDown()
            provider.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics(), cacheRoot: root)
        _ = try await pipeline.load(ArtworkImageRequest(
            rawURL: "\(provider.baseURL.absoluteString)/poster.png",
            server: ArtworkServerContext(
                baseURL: server.baseURL, accessToken: "account", profileID: "p", profileToken: "pin-proof")))
        let request = try #require(server.captured.first)
        #expect(request.header("Authorization") == nil)
        #expect(request.header("X-Profile-Token") == nil)
        #expect(request.header("X-Profile-Id") == nil)
    }
}

// MARK: - AST-06, AST-07: logs and residual data

struct ResidualDataTests {
    @Test @MainActor
    func signingOutRemovesTheServersCachedArtworkOnly() async throws {
        let png = SiloStubResponse(status: 200, headers: ["Content-Type": "image/png"], body: ArtworkTestFixtures.png)
        let departing = SiloStubHost([png])
        let other = SiloStubHost([png])
        let root = URL.temporaryDirectory.appending(path: "artwork-sign-out-\(UUID().uuidString)")
        defer {
            departing.tearDown()
            other.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics(), cacheRoot: root)
        func load(_ host: SiloStubHost) async throws -> ArtworkCacheSource {
            try await pipeline.load(ArtworkImageRequest(
                rawURL: "/photo.png", server: ArtworkServerContext(baseURL: host.baseURL))).cache
        }
        for host in [departing, other] { #expect(try await load(host) == .miss) }
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        defer { controller.stop() }
        controller.artworkPipeline = pipeline
        controller.rememberedProfiles = RememberedProfileStore(
            defaults: try #require(UserDefaults(suiteName: "sign-out-\(UUID().uuidString)")))
        controller.signInModel = SignInModel(
            flow: SignInFlow(client: AuthenticationClient(), openBrowser: { _ in }),
            baseURL: departing.baseURL, serverID: nil)

        await controller.signOut()

        #expect(try await load(departing) == .miss)
        #expect(try await load(other) == .memoryHit)
        await pipeline.clearMemoryCache()
        #expect(try await load(other) == .diskHit)
    }

    @Test
    func theUnifiedLogNamesNoServerOrArtwork() async throws {
        let host = SiloStubHost([SiloStubResponse(status: 404)])
        let root = URL.temporaryDirectory.appending(path: "artwork-log-\(UUID().uuidString)")
        defer {
            host.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let diagnostics = SiloDiagnostics()
        let pipeline = ArtworkImagePipeline(
            session: SiloStubProtocol.session(), diagnostics: diagnostics, cacheRoot: root)
        _ = try? await pipeline.load(ArtworkImageRequest(
            rawURL: "/profile-avatars/user-7/photo.png", kind: .profilePhoto, mediaID: "movie:title",
            server: ArtworkServerContext(baseURL: host.baseURL)))
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.artwork?.resolvedURL?.contains("user-7") == true)
        let line = SiloDiagnostics.consoleMessage(record)
        #expect(line.contains("http_404"))
        for value in [host.host, "user-7", "photo.png", "movie:title"] { #expect(!line.contains(value)) }
    }
}

// MARK: - AST-10: subtitle parsing cost

struct SubtitleParsingCostTests {
    private func cues(_ text: String) -> [[String]] {
        SubtitleDocument.cues(in: "[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,\(text)\n").map(\.lines)
    }

    /// Quadratic matching took about 9 seconds for 16,000 braces, so this many
    /// would run for hours.
    @Test(.timeLimit(.minutes(1)))
    func aLineOfOpenBracesParsesInOnePass() {
        #expect(cues(String(repeating: "{", count: 1_000_000)).count == 1)
        #expect(cues(String(repeating: "{a}", count: 300_000) + "Hello") == [["Hello"]])
    }

    @Test
    func overrideBlocksKeepTheirMeaning() {
        #expect(cues(#"{\i1}Hello{\i0} there\NSecond, line"#) == [["Hello there", "Second, line"]])
        #expect(cues(#"{a{b}c}d"#) == [["c}d"]])
        #expect(cues("Hello {unclosed") == [["Hello {unclosed"]])
        #expect(cues(#"{\an7\p1}m 0 0 l 1 1{\p0}"#).isEmpty)
        #expect(cues(#"Hello {\p2 unclosed"#).isEmpty)
        #expect(cues(#"{\p0\pos(1,2)}Hello"#) == [["Hello"]])
    }
}

// MARK: - AST-13: forgetting a server

@MainActor
struct ForgottenSessionTests {
    private let session = ForgottenSession(
        credentials: StoredCredentials(accessToken: "access", refreshToken: "refresh"),
        baseURL: testURL("https://silo.test"), serverID: "one")

    @Test
    func theServerIsToldToEndTheSession() async {
        let client = SessionStub()
        await session.end(client: client) { _ in "one" }
        #expect(client.bearerTokens == ["access"])
        #expect(client.refreshedWith.isEmpty)
    }

    @Test
    func anotherServerAtTheAddressReceivesNoToken() async {
        let client = SessionStub()
        await session.end(client: client) { _ in "two" }
        await session.end(client: client) { _ in throw URLError(.cannotConnectToHost) }
        #expect(client.bearerTokens.isEmpty)
        #expect(client.refreshedWith.isEmpty)
    }

    @Test
    func anExpiredAccessTokenIsRenewedOnceToSignOut() async throws {
        let server = SiloStubHost([
            .problem(401, #"{"type":"https://silo.test/problems/session_expired","title":"Unauthorized","# +
                #""status":401,"detail":"Expired","instance":"/api/v2/auth/logout"}"#),
            .json(200, #"{"access_token":"new","refresh_token":"next","expires_in":60}"#),
            .noContent
        ])
        defer { server.tearDown() }
        let expired = ForgottenSession(
            credentials: session.credentials, baseURL: server.baseURL, serverID: nil)
        let client = AuthenticationClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        await expired.end(client: client) { _ in "" }
        let requests = server.captured
        #expect(requests.map(\.url.path) == ["/api/v2/auth/logout", "/api/v2/auth/refresh", "/api/v2/auth/logout"])
        #expect(requests.last?.header("Authorization") == "Bearer new")
    }
}

// MARK: - AST-08: phone remote prompts

@MainActor
struct PhoneRemoteConsentTests {
    @Test
    func anUnapprovedRequestDelaysTheNextPrompt() {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        var pause = PhoneRemote.ConsentPause()
        #expect(pause.admits(at: now))
        pause.begin(at: now)
        #expect(!pause.admits(at: now.addingTimeInterval(PhoneRemote.ConsentPause.length - 1)))
        #expect(pause.admits(at: now.addingTimeInterval(PhoneRemote.ConsentPause.length)))
    }
}
