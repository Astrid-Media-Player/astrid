//
//  LiveTVContractTests.swift
//  AstridTests
//
//  The TV documents against Silo's own contract fixtures, and the requests
//  Astrid sends for them.
//

import AetherEngine
import CoreGraphics
import Foundation
import Testing

@testable import Astrid

enum LiveTVFixture {
    static func decode<Value: Decodable>(_ type: Value.Type, _ name: String) throws -> Value {
        try JSONDecoder().decode(type, from: FixtureFile.data(name, folder: "TV"))
    }

    static func instant(_ raw: String) throws -> Date { try #require(TVInstant.parse(raw)) }
}

@Suite("Live TV contract")
struct LiveTVContractTests {
    private static let base = URL(string: "http://silo.test:8090/silo") ?? URL(fileURLWithPath: "/")

    @Test func capabilityDecidesWhatIsOffered() throws {
        let available = try LiveTVFixture.decode(TVCapability.self, "tv_capabilities_available")
        #expect(available.isAvailable)
        #expect(!available.playsLiveSources)
        #expect(available.liveBufferDefaultSeconds == nil)
        let disabled = try LiveTVFixture.decode(TVCapability.self, "tv_capabilities_disabled")
        #expect(!disabled.isAvailable)
        // An older or later document still decodes.
        let sparse = try JSONDecoder().decode(
            TVCapability.self, from: Data(#"{"state":"available","allowed":true,"later":1}"#.utf8))
        #expect(sparse.isAvailable && !sparse.liveHEVC)
    }

    @Test func bridgeStateNamesWhyThereIsNoLiveTV() {
        func name(_ availability: LiveTVModel.Availability) -> String { WebLiveTVState(availability).availability }
        #expect(name(.unknown) == "unknown")
        #expect(name(.unsupported) == "unsupported")
        #expect(name(.failed(LoadFailure(kind: .unreachable))) == "error")
        #expect(name(.known(TVCapability(state: "available", allowed: true))) == "available")
        #expect(name(.known(TVCapability(state: "available", allowed: false))) == "notAllowed")
        #expect(name(.known(TVCapability(state: "disabled", allowed: false))) == "disabled")
        #expect(name(.known(TVCapability(state: "not_configured", allowed: false))) == "notConfigured")
    }

    @Test func onNowReadsEpisodesAndFilms() throws {
        let page = try LiveTVFixture.decode(TVOnNowPage.self, "tv_on_now")
        let item = WebLiveTVItem(try #require(page.items.first), baseURL: Self.base)
        #expect(item.now?.title == "The Glass Horizon")
        #expect(item.now?.detail == "Science Fiction · Thriller · PG-13")
        let now = try #require(page.items.first?.now)
        let detail = WebLiveTVProgramDetail(now.program, summary: now.summary, baseURL: Self.base)
        #expect(detail.contentRatingGuidance?.original == "PG-13" && detail.genres.count == 2)
        // An episode is named after its series, with its own title beneath.
        #expect(item.next?.title == "The Long Voyage")
        #expect(item.next?.detail == "S2 E5 · Landfall")
        // Signed artwork is resolved below the server's proxy path, untouched.
        let logo = try #require(item.channel.logoURL)
        #expect(logo.hasPrefix("http://silo.test:8090/silo/api/v2/artwork/"))
        #expect(logo.contains("sig=c2lnbmVk"))
    }

    @Test func guideKeepsBlocksAndTreatsUnknownStatusesAsNothingOn() throws {
        let page = try LiveTVFixture.decode(TVGuidePage.self, "tv_guide_block")
        let cells = try #require(page.items.first).cells.map { WebLiveTVGuide.cell($0, baseURL: Self.base) }
        #expect(cells.map(\.kind) == ["program", "block", "program"])
        #expect(cells[1].count == 12 && cells[1].program == nil)
        // A programme keeps its own times when the window cuts its cell.
        #expect(try #require(cells[0].program).startMs < cells[0].startMs)
        let later = try JSONDecoder().decode(TVGuidePage.Cell.self, from: Data(
            #"{"start_at":"2026-01-02T18:00:00Z","end_at":"2026-01-02T18:30:00Z","status":"advert"}"#.utf8))
        #expect(WebLiveTVGuide.cell(later, baseURL: Self.base).kind == "unavailable")
    }

    @Test func aBroadcastStartPlaysTheTunedFileAndWritesNoProgress() async throws {
        let watch = try WatchState(data: PlaybackStartingTests.watchDocument(fileIDs: ["41", "42"]))
        let starter = PlaybackStarter(client: FakePlaybackClient(
            watch: watch, capabilities: PlaybackStartingTests.capabilities))
        let request = try await starter.prepare(
            itemID: "movie-1", scope: PlaybackStartingTests.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: PlaybackStartingTests.probe,
            broadcast: Broadcast(scheduledFileID: 42, selection: .scheduled, livePosition: { 2045.5 }))
        let body = request.startRequest.encoded()
        // Not the file the server prefers for a library play.
        #expect(body["file_id"] as? String == "42")
        #expect(body["start_position"] as? Double == 2045.5)
        #expect(body["origin"] as? String == "tv")
        #expect(body["progress_persistence"] as? String == "client")
        #expect(body["allow_alternate_versions"] == nil)
        #expect(request.isBroadcast && !request.autoPlayNext && !request.prompts.nextUpEnabled)

        let library = try await starter.prepare(
            itemID: "movie-1", scope: PlaybackStartingTests.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: PlaybackStartingTests.probe)
        #expect(library.startRequest.encoded()["origin"] == nil)
        #expect(library.startRequest.encoded()["allow_alternate_versions"] == nil)
    }

    @Test func aFileTheProfileCannotOpenIsNotSwappedForAnother() async throws {
        let watch = try WatchState(data: PlaybackStartingTests.watchDocument(fileIDs: ["41"]))
        await #expect(throws: PlaybackStartError.noVersions) {
            try await PlaybackStarter(client: FakePlaybackClient(
                watch: watch, capabilities: PlaybackStartingTests.capabilities))
                .prepare(itemID: "movie-1", scope: PlaybackStartingTests.scope, attemptID: "attempt-abcdefgh",
                         capabilitiesProbe: PlaybackStartingTests.probe,
                         broadcast: Broadcast(scheduledFileID: 42, livePosition: { 0 }))
        }
    }

    @Test func readinessWaitDoesNotOptIntoPartialSegments() async throws {
        let capability = try JSONDecoder().decode(
            TVCapability.self, from: Data(#"{"state":"available","allowed":true,"live_quick_start":true}"#.utf8))
        #expect(capability.liveQuickStart)
        let older = try LiveTVFixture.decode(TVCapability.self, "tv_capabilities_available")
        #expect(!older.liveQuickStart)
        let disabled = try JSONDecoder().decode(
            TVCapability.self, from: Data(#"{"state":"available","allowed":true,"live_quick_start":false}"#.utf8))
        #expect(!disabled.liveQuickStart)
        let fixture = try FixtureFile.data("tv_live_session_direct", folder: "TV")
        let host = SiloStubHost([.init(status: 200, headers: ["Content-Type": "application/json"], body: fixture)])
        defer { host.tearDown() }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let start = TVLiveStart(
            installationID: "installation", playerInstanceID: "player", attemptID: "attempt",
            clientCapabilities: .init(direct: .init(videoCodecs: ["h264"], audioCodecs: ["aac"], dynamicRanges: nil)))
        _ = try await client.startTVLiveSession(channelID: "ch-104", start, scope)
        let session = try await client.tvLiveSession("session-7", wait: true, scope)
        _ = try await client.tvLiveSession("session-7", wait: false, scope)
        #expect(session.quickStart == false)
        #expect(session.isDirect)
        let requests = host.captured
        try #require(requests.count == 3)
        let sent = try #require(requests[0].bodyJSON?["client_capabilities"] as? [String: Any])
        #expect(sent["direct"] != nil)
        #expect(sent["quick_start"] == nil)
        #expect(requests[1].method == "GET")
        #expect(requests[1].url.path == "/api/v2/tv/sessions/session-7")
        #expect(requests[1].url.query == "wait_seconds=10")
        #expect(requests[2].url.query == nil)
    }

    @Test func directGrantStaysOnTheServerAndOutOfLogs() throws {
        var session = try LiveTVFixture.decode(TVLiveSession.self, "tv_live_session_direct")
        #expect(session.isDirect)
        #expect(session.playlistURL.isEmpty)
        #expect(session.mediaURL(baseURL: Self.base)?.path == "/silo/api/v2/tv/live/s/grant-session-7/stream.ts")
        session.streamURL = "/api/v2/tv/live/s/a%2Fb/stream.ts?sig=a%2Bb"
        #expect(session.mediaURL(baseURL: Self.base)?.absoluteString.hasSuffix("a%2Fb/stream.ts?sig=a%2Bb") == true)
        for path in ["https://elsewhere.test/stream.ts", "/api/v2/tv/live/%2e%2e/account", ""] {
            session.streamURL = path
            #expect(session.mediaURL(baseURL: Self.base) == nil)
        }
        let body = SiloRedactor.body(
            try FixtureFile.data("tv_live_session_direct", folder: "TV"), contentType: "application/json", inRequest: false)
        let text = try #require(body.text)
        #expect(!text.contains("grant-session-7"))
    }

    @Test @MainActor func directNegotiationIsIndependentOfPlaylistHEVC() throws {
        let data = Data(#"{"state":"available","allowed":true,"live_direct":true}"#.utf8)
        let capability = try JSONDecoder().decode(TVCapability.self, from: data)
        #expect(capability.liveDirect)
        let probe = PlaybackCapabilityProbe(
            decoder: .init(videoCodecs: ["h264", "hevc"], audioCodecs: ["aac", "flac"], containers: ["mpegts"]),
            output: PlaybackOutput(hdrDetails: nil, display: nil), appVersion: "1", appBuild: "1", hlsEnabled: true)
        let capabilities = TVClientCapabilities.measured(probe, hevc: false, direct: true)
        #expect(capabilities.videoCodecs == nil)
        #expect(capabilities.direct?.videoCodecs == ["h264", "hevc"])
        #expect(capabilities.direct?.audioCodecs == ["aac"])
        #expect(capabilities.direct?.dynamicRanges == nil)
        #expect(TVClientCapabilities.measured(probe).direct == nil)
        let direct = AetherPlaybackEngine.liveOptions(direct: true, window: nil)
        #expect(direct.isLive && direct.liveSourcePlacesStart && direct.startsWithFirstAudioTrack)
        #expect(direct.softwarePathHardwareDecode && !direct.nativeRemoteHLS)
        #expect(direct.dvrWindowSeconds == nil)
        let hls = AetherPlaybackEngine.liveOptions(direct: false, window: 600)
        #expect(hls.nativeRemoteHLS && !hls.liveSourcePlacesStart)
        #expect(hls.dvrWindowSeconds == 600)
    }

    @Test func directRefusalsDistinguishWaitingFromReplacementAndRevocation() {
        func outcome(_ status: Int) -> DirectLiveReader.End {
            DirectLiveReader.refusal(HTTPURLResponse(
                url: Self.base, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "17"]))
        }
        #expect(outcome(503) == .retry(17))
        #expect(outcome(404) == .unsupported)
        #expect(outcome(410) == .expired)
        #expect(outcome(403) == .denied)
    }

    @Test func directReaderConsumesTheFirstBurstWithoutASecondRequest() async throws {
        let data = Data([0x47, 0x40, 0x11, 0x10, 0x00])
        let host = SiloStubHost([.init(status: 200, body: data)])
        defer { host.tearDown() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SiloStubProtocol.self]
        let reader = DirectLiveReader { _ in }
        defer { reader.close() }
        reader.open(host.baseURL.appendingPathComponent("stream.ts"), configuration: configuration)
        let read = await Task.detached {
            var result = Data()
            var buffer = [UInt8](repeating: 0, count: 3)
            while true {
                let count = reader.read(&buffer, size: 3)
                if count <= 0 { break }
                result.append(contentsOf: buffer.prefix(Int(count)))
            }
            return result
        }.value
        #expect(read == data)
        #expect(reader.termination == .eof)
        #expect(reader.seek(offset: 0, whence: 0) < 0)
        try #require(host.captured.count == 1)
        #expect(host.captured.first?.header("Range") == nil)
        #expect(host.captured.first?.header("Authorization") == nil)
    }

    @Test func releaseRefusedByAnOlderNodeRetriesOrdinaryDeletion() async throws {
        let problem = """
        {"type":"https://siloserver.org/docs/api/v2/problems/validation_failed","title":"Problem","status":422,
        "detail":"Unknown query parameter","instance":"urn:silo:request:1","errors":[]}
        """
        let host = SiloStubHost([.problem(422, problem), .noContent])
        defer { host.tearDown() }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        try await client.stopTVLiveSession("session-7", release: true, scope)
        #expect(host.captured.map(\.method) == ["DELETE", "DELETE"])
        #expect(host.captured.map(\.url.query) == ["release=true", nil])
    }

    @Test func diagnosticsNeverKeepASessionGrant() throws {
        let body = SiloRedactor.body(
            try FixtureFile.data("tv_live_session_ready", folder: "TV"), contentType: "application/json", inRequest: false)
        let text = try #require(body.text)
        #expect(!text.contains("grant-session-7"))
        #expect(text.contains("ch-104"))
    }

    @Test func baselineCapabilitiesNameNothing() throws {
        // An older server refuses `dynamic_ranges`, so nothing is sent unasked.
        #expect(try JSONEncoder().encode(TVClientCapabilities.baseline) == Data("{}".utf8))
        #expect(!TVClientCapabilities.baseline.takesHEVC)
    }

    @Test func realtimeFramesReachTheProfile() {
        func parse(_ text: String) -> ScanRealtimeFrame { .parse(Data(text.utf8)) }
        #expect(parse(#"{"type":"snapshot","channel":"tv","data":{"lineup_revision":"a"}}"#)
            == .tvEvent(.snapshot(lineupRevision: "a")))
        #expect(parse(#"{"type":"event","channel":"tv","event":"tv.guide_changed","data":{"lineup_revision":null}}"#)
            == .tvEvent(.guideChanged(lineupRevision: nil)))
        #expect(parse(#"{"type":"event","channel":"tv","event":"tv.collections_changed","data":{"lineup_revision":"b"}}"#)
            == .tvEvent(.collectionsChanged(lineupRevision: "b")))
        #expect(parse(#"{"type":"event","channel":"tv","event":"tv.session_ended","data":{"session_id":"s","reason":"outranked"}}"#)
            == .tvEvent(.sessionEnded(TVSessionEndedEvent(sessionID: "s", reason: "outranked"))))
        #expect(parse(#"{"type":"event","channel":"tv","event":"tv.later","data":{}}"#) == .ignore)
    }

    @Test @MainActor func settingsUseThisMacsZoneUntilOneIsChosen() {
        func settings(_ source: String) -> LiveTVModel.Settings {
            LiveTVModel.settings(from: EffectiveSettings(items: [
                EffectiveSettingValue(key: "tv.timezone", value: .string("Europe/Berlin"), source: source, scope: nil),
                EffectiveSettingValue(key: "tv.last_channel", value: .string("ch-1"), source: "profile_device", scope: nil)
            ]))
        }
        #expect(settings("default").timeZone == TimeZone.current.identifier)
        #expect(settings("profile").timeZone == "Europe/Berlin")
        #expect(settings("profile").lastChannelID == "ch-1")
        // A setting that cannot be read draws no logo.
        #expect(!settings("profile").showsScreenLogos)
    }

    @Test func timeZoneSettingOffersThisMacsZoneFirst() {
        func item(stored: String?) -> PreferenceItem? {
            let definition = SettingsManifestDefinition(
                key: "tv.timezone", label: "Time zone", description: "", category: "tv",
                allowedScopes: ["profile"], valueSchema: SettingsValueSchema(type: "time_zone"),
                defaultValue: .string("UTC"), deprecated: false, suggestedOptions: nil)
            let effective = EffectiveSettingValue(
                key: "tv.timezone", value: .string(stored ?? "UTC"),
                source: stored == nil ? "default" : "profile", scope: nil)
            return AccountPreferencesModel.groupedItems(
                manifest: SettingsManifest(revision: 39, definitions: [definition], optionSets: [:]),
                effectiveByKey: ["tv.timezone": effective])["tv"]?.first
        }
        // The server's UTC is a default nobody chose, before and after a reset.
        let unset = item(stored: nil)
        #expect(unset?.value == .string("") && unset?.defaultValue == .string(""))
        #expect(unset?.options.first?.label == "Match This Mac")
        #expect(item(stored: "Europe/Berlin")?.value == .string("Europe/Berlin"))
        // A name this Mac does not list is still shown as chosen.
        #expect(item(stored: "Made/Up")?.options.contains { $0.value == "Made/Up" } == true)
    }

    @Test func aChannelIsNamedAsOnItsCard() {
        #expect(TVText.channel("Movies Marathon", number: "1") == "Movies Marathon · Ch 1")
        #expect(TVText.channel("Movies Marathon", number: nil) == "Movies Marathon")
    }

    @Test func screenLogoFollowsThePositionInTheFile() throws {
        func logo(every: Int) throws -> TVOnScreenLogo {
            try JSONDecoder().decode(TVOnScreenLogo.self, from: Data("""
            {"enabled":true,"corner":"top_left","anchor":"picture","style":"color","width_percent":9,
             "margin_x_percent":4,"margin_y_percent":4,"opacity_percent":60,"every_seconds":\(every),
             "show_seconds":20,"avoid_credits":true,"show_on_tune":true}
            """.utf8))
        }
        let periodic = try logo(every: 900)
        #expect(PlayerScreenLogo.isDue(periodic, position: 5))
        #expect(!PlayerScreenLogo.isDue(periodic, position: 25))
        #expect(PlayerScreenLogo.isDue(periodic, position: 910))
        #expect(try PlayerScreenLogo.isDue(logo(every: 0), position: 500))

        // A showing due in the credits waits for their end, and one they reach is cut short.
        let version: [String: Any] = ["marker_segments": [
            ["kind": "credits", "start_seconds": 910, "end_seconds": 1000],
            ["kind": "intro", "start_seconds": 0, "end_seconds": 40],
            ["kind": "recap", "start_seconds": 50, "end_seconds": 50]
        ]]
        let markers = MarkerSpan.all(in: version)
        #expect(markers.map(\.start) == [0, 910])
        #expect(!PlayerScreenLogo.isDue(periodic, position: 5, markers: markers))
        #expect(PlayerScreenLogo.isDue(periodic, position: 45, markers: markers))
        #expect(!PlayerScreenLogo.isDue(periodic, position: 60, markers: markers))
        #expect(PlayerScreenLogo.isDue(periodic, position: 905, markers: markers))
        #expect(!PlayerScreenLogo.isDue(periodic, position: 911, markers: markers))
        #expect(MarkerSpan.all(in: ["credits": ["start_seconds": 5, "end_seconds": 9]]).count == 1)
    }

    @Test func screenLogoSitsInThePictureNotItsBars() throws {
        func area(_ anchor: String, corner: String = "top_left", aspect: CGFloat) throws -> CGRect? {
            let style = try JSONDecoder().decode(TVOnScreenLogo.self, from: Data("""
            {"enabled":true,"corner":"\(corner)","anchor":"\(anchor)","style":"color","width_percent":9,
             "margin_x_percent":4,"margin_y_percent":4,"opacity_percent":60,"every_seconds":0,
             "show_seconds":20,"avoid_credits":true,"show_on_tune":true}
            """.utf8))
            return PlayerScreenLogo.area(of: style, in: CGSize(width: 1600, height: 900), pictureAspect: aspect)
        }
        #expect(try area("picture", aspect: 2) == CGRect(x: 0, y: 50, width: 1600, height: 800))
        #expect(try area("picture", aspect: 1) == CGRect(x: 350, y: 0, width: 900, height: 900))
        #expect(try area("screen", aspect: 1) == CGRect(x: 0, y: 0, width: 1600, height: 900))
        // Unknown shapes and placements draw nothing.
        #expect(try area("picture", aspect: 0) == nil)
        #expect(try area("picture", corner: "middle", aspect: 2) == nil)
    }
}

extension LiveTVContractTests {
    @Test func connectionLossOnlyCountsAsEOFOnceTheStreamWasAccepted() throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: Self.base)
        let loss = URLError(.networkConnectionLost)
        let connecting = DirectLiveReader { _ in }
        connecting.urlSession(session, task: task, didCompleteWithError: loss)
        #expect(connecting.termination == .retry(0))

        for status in [200, 503] {
            let reader = DirectLiveReader { _ in }
            let response = try #require(HTTPURLResponse(
                url: Self.base, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "17"]))
            reader.urlSession(session, dataTask: task, didReceive: response) { _ in }
            reader.urlSession(session, task: task, didCompleteWithError: loss)
            #expect(reader.termination == (status == 200 ? .eof : .retry(17)))
        }
    }
}
