//
//  ThemeMusicTests.swift
//  Astrid
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

// MARK: - Client and wire shapes

@Suite("Theme song client")
struct ThemeSongClientTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://10.10.0.2:8090")!,
        accessToken: "token", profileID: "p-owner", profileToken: "pin-proof"
    )

    @Test
    func theCategoryCapabilityFixtureDecodes() throws {
        let json = Data(#"""
        {"revision": "42ceefb2e17cc998a422496d77d1d22148d1ea8897120f68e70384f33868c026",
         "state": "available", "allowed": true, "delivery": "routed", "transcode": true,
         "cluster_routing": true, "grant_lifetime_seconds": 300}
        """#.utf8)
        let capability = try JSONDecoder().decode(ThemeSongsCapability.self, from: json)
        #expect(capability.state == .available)
        #expect(capability.allowed)
        #expect(capability.delivery == .routed)
        #expect(capability.transcode)
        #expect(capability.clusterRouting)
        #expect(capability.grantLifetimeSeconds == 300)
        #expect(capability.isUsable)
    }

    @Test
    func aDisabledOrDeniedCapabilityIsNotUsable() throws {
        let denied = try JSONDecoder().decode(ThemeSongsCapability.self, from: Data(#"""
        {"state": "available", "allowed": false, "delivery": "local_direct_play",
         "transcode": false, "cluster_routing": false, "grant_lifetime_seconds": 300, "revision": "r"}
        """#.utf8))
        #expect(!denied.isUsable)
        let notConfigured = try JSONDecoder().decode(ThemeSongsCapability.self, from: Data(#"""
        {"state": "not_configured", "allowed": true, "delivery": "local_direct_play",
         "transcode": false, "cluster_routing": false, "grant_lifetime_seconds": 300, "revision": "r"}
        """#.utf8))
        #expect(!notConfigured.isUsable)
        #expect(notConfigured.state == .notConfigured)
    }

    @Test
    func thePlaybackFixturesDecode() throws {
        let original = try JSONDecoder().decode(ThemePlaybackGrant.self, from: Data(#"""
        {"url": "/api/v2/catalog/items/movie:heat-1995/themes/7/audio?token=fixture-theme-grant",
         "expires_at": "2026-01-02T03:09:05Z", "delivery": "original", "content_type": "audio/mpeg"}
        """#.utf8))
        #expect(original.delivery == .original)
        #expect(original.contentType == "audio/mpeg")
        #expect(original.url.contains("/themes/7/audio?token="))
        let converted = try JSONDecoder().decode(ThemePlaybackGrant.self, from: Data(#"""
        {"url": "/api/v2/catalog/items/movie:heat-1995/themes/7/audio?token=fixture-theme-grant",
         "expires_at": "2026-01-02T03:09:05.500Z", "delivery": "converted", "content_type": "audio/mp4"}
        """#.utf8))
        #expect(converted.delivery == .converted)
        #expect(converted.contentType == "audio/mp4")
    }

    @Test
    func theItemDetailThemesMemberDecodesFromTheContractFixtureShape() throws {
        let json = Data(#"""
        {"content_id": "movie:heat-1995", "type": "movie", "title": "Heat",
         "themes": {"owner_id": "movie:heat-1995",
           "items": [{"id": "7", "title": "Opening", "duration_seconds": 60, "container": "mp3"}]}}
        """#.utf8)
        let detail = try JSONDecoder().decode(TitleDetail.self, from: json)
        let themes = try #require(detail.themeSongs)
        #expect(themes.ownerID == "movie:heat-1995")
        #expect(themes.first?.id == "7")
        #expect(themes.first?.title == "Opening")
        #expect(themes.first?.durationSeconds == 60)
        #expect(themes.first?.container == "mp3")
        // An item detail without `themes` decodes as before.
        let plain = try JSONDecoder().decode(TitleDetail.self, from: Data(#"{"content_id":"movie:x","type":"movie"}"#.utf8))
        #expect(plain.themeSongs == nil)
    }

    @Test
    func requestingAPlaybackGrantPostsTheAcceptedFormats() async throws {
        let host = SiloStubHost([.json(200, #"""
        {"url": "/api/v2/catalog/items/movie:heat-1995/themes/7/audio?token=grant",
         "expires_at": "2026-01-02T03:09:05Z", "delivery": "original", "content_type": "audio/mpeg"}
        """#)])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: "pin-proof"
        )
        let client = HomeClient(session: SiloStubProtocol.session())
        let grant = try await client.themePlayback(
            ownerID: "movie:heat-1995", themeID: "7",
            acceptedFormats: [ThemeAudioFormat(container: "mp3", audioCodec: "mp3")], scope
        )
        #expect(grant.delivery == .original)
        let request = try #require(host.captured.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/catalog/items/movie:heat-1995/themes/7/playback")
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("X-Profile-Token") == "pin-proof")
        #expect(request.header("Authorization") == "Bearer token")
        let body = try #require(request.bodyJSON)
        let formats = try #require(body["accepted_formats"] as? [[String: String]])
        #expect(formats == [["container": "mp3", "audio_codec": "mp3"]])
    }

    @Test
    func theThemeQueryKeepsTheCatalogIdAsOneSegment() {
        let url = TitleRequestURL.themePlayback(
            ownerID: "movie:heat-1995", themeID: "7", baseURL: URL(string: "http://host:8090")!
        )
        #expect(url.path == "/api/v2/catalog/items/movie:heat-1995/themes/7/playback")
    }
}

// MARK: - Title theme music model

/// A scriptable transport: records every call and lets a test drive the
/// events the AVPlayer transport would report.
@MainActor
final class ThemeAudioTransportSpy: TitleThemeAudioTransport {
    var isLoaded = false
    var volume: Float = 0
    var currentTime: Double = 0
    var loop = false
    var onProgress: (() -> Void)?
    var onEnded: (() -> Void)?
    var onFailed: (() -> Void)?

    var loadedURLs: [URL] = []
    var playCount = 0
    var pauseCount = 0
    var stopCount = 0

    func load(url: URL) {
        loadedURLs.append(url)
        isLoaded = true
    }
    func play() { playCount += 1 }
    func pause() { pauseCount += 1 }
    func setVolume(_ volume: Float) { self.volume = volume }
    func stop() {
        stopCount += 1
        isLoaded = false
    }
}

/// One recorded `themePlayback` request: who asked for which theme and which
/// audio formats it accepts.
struct ThemePlaybackRequest: Sendable {
    let owner: String
    let theme: String
    let formats: [ThemeAudioFormat]
}

/// A scriptable theme reading: capabilities and grants, with call counts.
nonisolated final class ThemeSongReadingStub: ThemeSongReading, @unchecked Sendable {
    static let availableCapability = ThemeSongsCapability(
        state: .available, allowed: true, delivery: .routed, transcode: true,
        clusterRouting: true, grantLifetimeSeconds: 300, revision: "r1"
    )
    static let originalGrant = ThemePlaybackGrant(
        url: "/api/v2/catalog/items/movie:heat-1995/themes/7/audio?token=grant-1",
        expiresAt: Date(timeIntervalSince1970: 1_800_000_000), delivery: .original, contentType: "audio/mpeg"
    )

    var capability: ThemeSongsCapability = ThemeSongReadingStub.availableCapability
    var capabilityError = false
    var grant: ThemePlaybackGrant = ThemeSongReadingStub.originalGrant
    var grantError = false
    private(set) var capabilityReads = 0
    private(set) var requests: [ThemePlaybackRequest] = []

    func setCapability(_ value: ThemeSongsCapability) { capability = value }
    func setCapabilityError(_ failing: Bool) { capabilityError = failing }
    func setGrant(_ value: ThemePlaybackGrant) { grant = value }
    func setGrantError(_ failing: Bool) { grantError = failing }

    func themeSongsCapability(_ scope: ProfileScope) async throws -> ThemeSongsCapability {
        capabilityReads += 1
        if capabilityError { throw SiloAPIError.malformedProblem(statusCode: 500) }
        return capability
    }

    func themePlayback(
        ownerID: String, themeID: String, acceptedFormats: [ThemeAudioFormat], _ scope: ProfileScope
    ) async throws -> ThemePlaybackGrant {
        requests.append(ThemePlaybackRequest(owner: ownerID, theme: themeID, formats: acceptedFormats))
        if grantError { throw SiloAPIError.malformedProblem(statusCode: 404) }
        return grant
    }
}

@MainActor
@Suite("Title theme music model")
struct TitleThemeMusicModelTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://10.0.0.2:8090")!, accessToken: "token", profileID: "p", profileToken: nil
    )
    private let enabled = ThemeMusicPreferences(enabled: true, loop: false)

    private func makeModel(
        reading: ThemeSongReadingStub,
        transport: ThemeAudioTransportSpy? = nil
    ) -> (TitleThemeMusicModel, ThemeAudioTransportSpy) {
        let transport = transport ?? ThemeAudioTransportSpy()
        let model = TitleThemeMusicModel(
            reading: reading,
            scope: { [scope] in scope },
            transport: transport,
            fadeStep: 0
        )
        return (model, transport)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }

    private let themes = ThemeSongSet(
        ownerID: "movie:heat-1995",
        items: [ThemeSong(id: "7", title: "Opening", durationSeconds: 60, container: "mp3")]
    )

    @Test
    func themeMusicIsOptIn() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(transport.loadedURLs.isEmpty)
        #expect(await reading.requests.isEmpty)

        model.setPreferences(enabled)
        await settle()
        #expect(await reading.requests.count == 1)
        #expect(await reading.requests.first?.owner == "movie:heat-1995")
        #expect(await reading.requests.first?.theme == "7")
        #expect(transport.loadedURLs.count == 1)
        #expect(transport.playCount >= 1)
        #expect(model.activeOwner == "movie:heat-1995")
    }

    @Test
    func theGrantURLIsResolvedAgainstTheServerAndTheDecodedFormatsAreSent() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(transport.loadedURLs.first?.absoluteString
            == "http://10.0.0.2:8090/api/v2/catalog/items/movie:heat-1995/themes/7/audio?token=grant-1")
        let formats = await reading.requests.first?.formats ?? []
        #expect(formats.contains(ThemeAudioFormat(container: "mp4", audioCodec: "aac")))
        #expect(formats.contains(ThemeAudioFormat(container: "mp3", audioCodec: "mp3")))
    }

    @Test
    func aGrantCanOnlyNameHTTPAudio() {
        let (model, _) = makeModel(reading: ThemeSongReadingStub())
        #expect(model.resolve("file:///etc/hosts", against: scope.baseURL) == nil)
        #expect(model.resolve("https://proxy.test/audio?token=a", against: scope.baseURL) != nil)
    }

    @Test
    func anUnavailableCapabilityKeepsThemeMusicOff() async {
        let reading = ThemeSongReadingStub()
        await reading.setCapability(ThemeSongsCapability(
            state: .notConfigured, allowed: true, delivery: .localDirectPlay, transcode: false,
            clusterRouting: false, grantLifetimeSeconds: 300, revision: "r1"
        ))
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(model.capability?.state == .notConfigured)
        #expect(transport.loadedURLs.isEmpty)
        #expect(await reading.requests.isEmpty)
    }

    @Test
    func aGapPostDestinationStopsThePreviousTitlesMusicAndATitleWithoutThemesRequestsNothing() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(model.activeOwner == "movie:heat-1995")

        model.setDestination(.title(itemID: "movie:other", themes: nil))
        await settle()
        #expect(model.activeOwner == nil)
        #expect(transport.loadedURLs.count == 1)
        #expect(await reading.requests.count == 1)

        model.setDestination(.none)
        await settle()
        #expect(model.activeOwner == nil)
    }

    @Test
    func theLoopSettingIsAppliedToOriginalAudioAndAConvertedLoopReplaysWithAFreshGrant() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(ThemeMusicPreferences(enabled: true, loop: true))
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(transport.loop == true)

        // Turning looping off on the loaded original clears the item's loop.
        model.setPreferences(ThemeMusicPreferences(enabled: true, loop: false))
        #expect(transport.loop == false)

        // A converted theme cannot loop natively: the transport's loop stays
        // off, and an end replays it with a fresh grant.
        await reading.setGrant(ThemePlaybackGrant(
            url: "/api/v2/catalog/items/movie:heat-1995/themes/7/audio?token=converted-1",
            expiresAt: Date(timeIntervalSince1970: 1_800_000_000), delivery: .converted, contentType: "audio/mp4"
        ))
        model.setPreferences(ThemeMusicPreferences(enabled: true, loop: true))
        model.setDestination(.title(itemID: "movie:series", themes: themes))
        await settle()
        #expect(model.isConverted)
        #expect(transport.loop == false)
        #expect(await reading.requests.count == 2)
        transport.currentTime = 12
        transport.onEnded?()
        await settle()
        #expect(await reading.requests.count == 3)
        #expect(transport.loadedURLs.count == 3)
    }

    @Test
    func aFailedAudioURLIsRetriedOnceWithAFreshGrant() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(await reading.requests.count == 1)
        #expect(transport.loadedURLs.count == 1)

        transport.onFailed?()
        await settle()
        #expect(await reading.requests.count == 2)
        #expect(transport.loadedURLs.count == 2)

        // The retry budget is spent: a second failure gives up.
        transport.onFailed?()
        await settle()
        #expect(await reading.requests.count == 2)
        #expect(model.activeOwner == nil)
    }

    @Test
    func playbackProgressResetsTheRetryBudget() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        transport.onFailed?()
        await settle()
        #expect(await reading.requests.count == 2)
        // A later expiry after the theme played gets its single retry again.
        transport.onProgress?()
        transport.onFailed?()
        await settle()
        #expect(await reading.requests.count == 3)
    }

    @Test
    func anUnresolvedDestinationSuspendsTheSamePagesThemeAndResumesTheSameOwner() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await model.loadTask?.value
        await model.fadeTask?.value
        #expect(transport.volume == 0.15)
        let playsBefore = transport.playCount

        model.setDestination(.loading(itemID: "movie:heat-1995"))
        #expect(model.isSuspended)
        #expect(transport.pauseCount >= 1)
        #expect(model.activeOwner == "movie:heat-1995")
        #expect(transport.loadedURLs.count == 1)

        // The same page's detail lands again: the same item resumes without a
        // fresh grant or a second load.
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await model.fadeTask?.value
        #expect(transport.volume == 0.15)
        #expect(!model.isSuspended)
        #expect(await reading.requests.count == 1)
        #expect(transport.loadedURLs.count == 1)
        #expect(transport.playCount > playsBefore)

        // An unresolved destination for a *different* page settles nothing
        // of the old one.
        model.setDestination(.loading(itemID: "movie:other"))
        #expect(!model.isSuspended)
        #expect(model.activeOwner == nil)
    }

    @Test
    func fullPlayerSuspendsTheThemeAndDefersNewTitlesUntilBrowsingReturns() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await model.loadTask?.value
        #expect(model.activeOwner == "movie:heat-1995")

        model.setPlayerCoversPage(true)
        #expect(transport.pauseCount == 1)
        model.setPlayerCoversPage(false)
        #expect(transport.playCount == 2)
        #expect(transport.loadedURLs.count == 1)

        model.setPlayerCoversPage(true)
        let otherThemes = ThemeSongSet(
            ownerID: "series:other",
            items: [ThemeSong(id: "9", title: "Other", durationSeconds: 30, container: "mp3")]
        )
        model.setDestination(.title(itemID: "series:other", themes: otherThemes))
        #expect(model.activeOwner == nil)
        #expect(await reading.requests.count == 1)
        model.setPlayerCoversPage(false)
        await model.loadTask?.value
        #expect(model.activeOwner == "series:other")
        #expect(await reading.requests.count == 2)
    }

    @Test
    func signOutOrProfileChangeResetsThePlayer() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        model.reset()
        #expect(model.preferences == .off)
        #expect(model.activeOwner == nil)
        #expect(model.destination == .none)
        #expect(transport.isLoaded == false)
        // A report after a reset does nothing until the player is given
        // preferences again.
        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(transport.loadedURLs.count == 1)
    }

    @Test
    func aLoadingReportBeforeTheSettledDetailStartsFreshWhenTheDetailLands() async {
        let reading = ThemeSongReadingStub()
        let (model, transport) = makeModel(reading: reading)
        model.setPreferences(enabled)
        // The title screen reports the unresolved page first, then the
        // settled detail: nothing loads until the detail is in.
        model.setDestination(.loading(itemID: "movie:heat-1995"))
        await settle()
        #expect(await reading.requests.isEmpty)
        #expect(transport.loadedURLs.isEmpty)

        model.setDestination(.title(itemID: "movie:heat-1995", themes: themes))
        await settle()
        #expect(await reading.requests.count == 1)
        #expect(transport.loadedURLs.count == 1)
        #expect(transport.playCount >= 1)
    }
}
