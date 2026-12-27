//
//  SubtitleBrowseSessionTests.swift
//  AstridTests
//
//  The in-player "Browse Subtitles…" session flow: downloading a result
//  through Silo, replanning the track and activating it in place.
//

import CoreGraphics
import Foundation
import SwiftData
import Testing

@testable import Astrid

// MARK: - Session handoff

/// The pieces a browse session test drives together.
@MainActor
struct SubtitleBrowseSessionHarness {
    let session: PlayerSession
    let model: PlayerModel
    let coordinator: PlaybackCoordinator
}

@MainActor
struct SubtitleBrowseSessionTests {
    private let baseURL = URL(string: "https://silo.example.com")!

    @Test
    func audioSwitchUsesFileOrdinalAndKeepsTheDirectClock() async throws {
        let transport = ScriptedSubtitleTransport()
        let engine = ScriptedSubtitleEngine()
        let harness = await makeSession(transport: transport, engine: engine)
        engine.audioOptions = [
            AudioTrackOption(index: 0, id: "English", name: "English", language: "en", isSelected: true),
            AudioTrackOption(index: 1, id: "French", name: "French", language: "fr", isSelected: false)
        ]
        let wanted = TrackIdentity(id: "file:42:audio:1", index: 1)
        let replacement = Self.plan(fileID: 42, position: 590, inventory: [], audio: wanted)
        transport.replanAnswer = { _ in .playable(replacement) }
        harness.session.select(audio: TrackIdentity(id: "French", index: 1))
        _ = await (harness.session.replanTask?.value, harness.session.audioSwitch?.task.value)
        #expect(transport.replanRequests.first?.selectedTracks?.audio == TrackSelection(id: wanted.id, index: 1))
        #expect(harness.coordinator.sourcePosition() == 600)
        #expect(engine.loadedPlans.isEmpty)
        #expect(harness.model.selectedAudio == wanted)
        #expect(engine.chosenAudio == wanted)
        #expect(harness.model.audioChoices.filter(\.isSelected).map(\.index) == [1])
    }

    @Test
    func withdrawnPlanIsExcludedAndStaleCommandsDoNothing() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let next = Self.plan(fileID: 42, position: 600, inventory: [], key: "replacement")
        transport.replanAnswer = { _ in .playable(next) }
        let frame = try JSONDecoder().decode(PlaybackControl.Frame.self, from: Data("""
        {"type":"command","name":"plan_invalidated","session_id":"session-1","command_id":"c",
         "payload":{"plan_id":"plan:1","reason":"video_copy_unsafe"}}
        """.utf8))
        #expect(await harness.session.handleControl(frame))
        #expect(await harness.session.handleControl(frame))
        #expect(transport.replanRequests.count == 1)
        #expect(transport.replanRequests.first?.operation == .failureRecovery)
        #expect(transport.replanRequests.first?.attemptedPlanKeys == ["v3:initial"])
    }

    @Test
    func correctedSidecarReplacesCachedCues() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let plan = try #require(harness.coordinator.currentPlan)
        harness.session.applySubtitleLocally(plan.subtitle.inventory.first, plan: plan)
        await harness.session.subtitleLoadTask?.value
        transport.fetchSubtitleData = Data("WEBVTT\n\n00:10:00.000 --> 00:10:05.000\nCorrected".utf8)
        let frame = try JSONDecoder().decode(PlaybackControl.Frame.self, from: Data("""
        {"type":"event","name":"subtitle_timing_changed","session_id":"session-1","payload":{"file_id":42}}
        """.utf8))
        #expect(await harness.session.handleControl(frame))
        await harness.session.subtitleLoadTask?.value
        #expect(harness.model.subtitleCueText == "Corrected")
    }

    @Test
    func subtitleSwitchKeepsTheLiveClockAndPlayingPhase() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let base = try #require(harness.coordinator.currentPlan)
        let active = Self.activatedPlan(base)
        transport.replanAnswer = { _ in .playable(active) }
        harness.coordinator.noteFirstFrame()
        harness.coordinator.notePlayerPosition(604.5)
        harness.session.select(subtitle: try #require(active.subtitle.inventory.last))
        await harness.session.replanTask?.value
        #expect(transport.replanRequests.count == 1)
        #expect(harness.coordinator.sourcePosition() == 604.5)
        #expect(harness.coordinator.phase == .playing)
    }

    @Test
    func delayPersistsOnlyForTheSameServerProfileAndEpisode() async throws {
        let container = try ModelContainer(
            for: SubtitleDelay.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        func store(_ item: String, profile: String = "p1", server: String = "one") -> SubtitleDelayStore {
            SubtitleDelayStore(container: container, server: server, profile: profile, item: item)
        }
        let harness = await makeSession(transport: ScriptedSubtitleTransport(), engine: ScriptedSubtitleEngine())
        harness.session.subtitleDelayStore = store("e1")
        harness.session.setSubtitleDelay(1.5)
        #expect(store("e1").load() == 1.5)
        harness.session.setSubtitleDelay(-0.5)
        #expect(store("e1").load() == -0.5)
        #expect(store("e2").load() == 0)
        #expect(store("e1", profile: "p2").load() == 0)
        #expect(store("e1", server: "two").load() == 0)
        harness.session.setSubtitleDelay(0)
        #expect(store("e1").load() == 0)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<SubtitleDelay>()) == 0)
    }

    @Test
    func alwaysOnUsesThePlanIdentityOnceAndKeepsTheResumePoint() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine(), seriesID: "series-1")
        let base = try #require(harness.coordinator.currentPlan)
        let active = Self.activatedPlan(base)
        let plan = Self.plan(fileID: 42, position: 600, inventory: active.subtitle.inventory)
        transport.replanPlan = plan
        transport.replanAnswer = { _ in .playable(active) }
        harness.coordinator.notePlayerPosition(0)
        try await harness.coordinator.adopt(.playable(plan))
        let watch = try WatchState(data: Data("""
            {"effective_subtitle_mode":"always","effective_subtitle_language":"eng"}
            """.utf8))
        harness.session.initialSubtitlePreference = InitialSubtitlePreference(
            watch: watch, settings: EffectiveSettings(items: []))
        harness.session.applyInitialSubtitles(for: plan)
        await harness.session.replanTask?.value
        #expect(transport.replanRequests.count == 1)
        #expect(transport.replanRequests.first?.positionSeconds == 600)
        #expect(transport.replanRequests.first?.selectedTracks?.subtitle?.id == "file:42:subtitle:1")
        #expect(harness.model.selectedSubtitle?.language == "en")
        #expect(harness.model.isOverlaySubtitleActive)
        #expect(harness.session.initialSubtitlePreference == nil)
        #expect(harness.session.subtitlePreferenceTask == nil)
    }

    @Test
    func savesOnlyConfirmedManualSeriesChoicesIncludingOff() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine(), seriesID: "series-1")
        let base = try #require(harness.coordinator.currentPlan)
        let active = Self.activatedPlan(base)
        let track = try #require(active.subtitle.inventory.last)
        let off = Self.plan(fileID: 42, position: 600, inventory: active.subtitle.inventory)
        harness.coordinator.adoptReplan(off)
        transport.replanAnswer = { _ in .playable(off) }
        harness.session.select(subtitle: track)
        await harness.session.replanTask?.value
        #expect(harness.session.subtitlePreferenceTask == nil)

        transport.replanAnswer = { _ in .playable(active) }
        harness.session.select(subtitle: track)
        await harness.session.replanTask?.value
        transport.replanAnswer = { _ in .playable(off) }
        harness.session.select(subtitle: nil)
        await harness.session.replanTask?.value
        await harness.session.subtitlePreferenceTask?.value
        #expect(transport.subtitleWrites.map(\.seriesID) == ["series-1", "series-1"])
        #expect(transport.subtitleWrites.map(\.track) == [track, nil])
    }

    @Test
    func itemSubtitleModeWinsAndOlderServersUseProfileSettings() throws {
        let settings = EffectiveSettings(items: [
            EffectiveSettingValue(key: "playback.subtitle_mode", value: .string("always"),
                                  source: "profile", scope: "profile")
        ])
        for mode in ["off", "auto"] {
            let watch = try WatchState(data: Data("{\"effective_subtitle_mode\":\"\(mode)\"}".utf8))
            #expect(InitialSubtitlePreference(watch: watch, settings: settings)?.mode.rawValue == mode)
        }
        let unknown = try WatchState(data: Data(#"{"effective_subtitle_mode":"unknown"}"#.utf8))
        #expect(InitialSubtitlePreference(watch: unknown, settings: settings) == nil)
        let watch = try WatchState(data: Data("{}".utf8))
        let preference = try #require(InitialSubtitlePreference(watch: watch, settings: settings))
        #expect(preference.mode == .always)
        #expect(preference.track(in: [], audioLanguage: nil) == nil)
        #expect(InitialSubtitlePreference(watch: watch, settings: EffectiveSettings(items: []))?.mode == .auto)
    }

    @Test
    func titleBrowserReturnsTheStoredIDWithoutStartingPlayback() async {
        let transport = ScriptedSubtitleTransport()
        let scope = ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil)
        let browser = TitleSubtitleBrowser(scope: scope, file: "42", client: transport)
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        var added: StoredSubtitle?
        browser.didAdd = { added = $0 }
        _ = await browser.addSubtitle(mediaFileID: "43", result: Self.searchResult, identity: identity)
        #expect(transport.downloads.isEmpty)
        #expect(added == nil)
        _ = await browser.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        #expect(added?.id == "777")
        #expect(transport.downloads.count == 1)
        #expect(transport.replanRequests.isEmpty)
    }

    @Test
    func titleNoneOverridesAutomaticSelection() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let plan = try #require(harness.coordinator.currentPlan)
        let watch = try WatchState(data: Data(#"{"effective_subtitle_mode":"always","effective_subtitle_language":"fr"}"#.utf8))
        harness.session.initialSubtitlePreference = InitialSubtitlePreference(watch: watch, settings: EffectiveSettings(items: []))
        harness.session.titleTracks = TitleTrackChoice(fileID: 42, audio: nil, subtitle: .off)
        harness.session.applyInitialSubtitles(for: plan)
        await harness.session.replanTask?.value
        #expect(transport.replanRequests.isEmpty)
        #expect(harness.model.selectedSubtitle == nil)
        #expect(harness.session.titleTracks == nil)
    }

    @Test
    func selectingAResultDownloadsReplansAndActivatesInPlace() async {
        let transport = ScriptedSubtitleTransport(search: SubtitleSearchResponse(results: [Self.searchResult]))
        transport.replanAnswer = { plan in .playable(Self.activatedPlan(plan)) }
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(
            transport: transport, engine: engine,
            scope: ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil))
        let session = sessionHarness.session
        let model = sessionHarness.model
        let coordinator = sessionHarness.coordinator
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)

        #expect(outcome == .activated(language: "en"))
        // Downloaded once, echoing the chosen result.
        #expect(transport.downloads.count == 1)
        #expect(transport.downloads.first?.mediaFileID == "42")
        #expect(transport.downloads.first?.result.id == "provider-result-1")
        // One track_change replan naming the downloaded ordinal.
        let replan = transport.replanRequests.first
        #expect(transport.replanRequests.count == 1)
        #expect(replan?.operation == .trackChange)
        #expect(replan?.selectedTracks?.subtitle?.index == 1)
        #expect(replan?.selectedTracks?.subtitle?.id == "file:42:subtitle:1")
        #expect(replan?.positionSeconds == 600)
        // The plan was adopted in place: the player was not reloaded or seeked.
        #expect(engine.loadedPlans.isEmpty)
        #expect(engine.seeks.isEmpty)
        #expect(coordinator.currentPlan?.subtitle.trackID == "file:42:subtitle:1")
        // The model reflects the new selection and the overlay renders it.
        #expect(model.selectedSubtitle?.storedSubtitleID == "777")
        #expect(model.selectedSubtitle?.trackID == "file:42:subtitle:1")
        #expect(model.isOverlaySubtitleActive)
        #expect(model.plan?.subtitle.inventory.contains { $0.trackID == "file:42:subtitle:1" } == true)
        // Playback position is untouched and playback state unchanged.
        #expect(model.positionSeconds == 600)
        #expect(model.wantsToPlay)
        #expect(model.stage == .playing)
    }

    @Test
    func aFailedDownloadReportsFailureAndNeverReplans() async {
        let transport = ScriptedSubtitleTransport()
        transport.downloadError = SiloAPIError.problem(
            SiloProblem(type: "https://silo/api/v2/problems/not_found", title: "Not Found",
                        status: 404, detail: "That subtitle is no longer available.", instance: "/api/v2/subtitles/download"))
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        let model = sessionHarness.model
        let coordinator = sessionHarness.coordinator
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        guard case .failed(let message) = outcome else {
            Issue.record("expected failed, got \(outcome)")
            return
        }
        #expect(message.contains("no longer available"))
        #expect(transport.replanRequests.isEmpty)
        #expect(engine.loadedPlans.isEmpty)
        #expect(model.selectedSubtitle == nil)
        #expect(coordinator.currentPlan?.subtitle.mode == .off)
    }

    @Test
    func providerFailureRetainsTheServerExplanation() async {
        let transport = ScriptedSubtitleTransport()
        transport.downloadError = SiloAPIError.problem(
            SiloProblem(type: "https://silo/api/v2/problems/unavailable", title: "Unavailable",
                        status: 503, detail: "Subtitle provider unavailable.", instance: "/api/v2/subtitles/download"))
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await harness.session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        #expect(outcome == .unknownOutcome("Subtitle provider unavailable."))
        #expect(transport.downloads.count == 1)
    }

    @Test
    func anUncertainDownloadIsReportedAsUnknownOutcome() async {
        let transport = ScriptedSubtitleTransport()
        transport.downloadError = SiloAPIError.network(URLError(.timedOut))
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        #expect(outcome == .unknownOutcome(L10n.string("The request timed out.")))
        #expect(transport.replanRequests.isEmpty)
    }

    @Test
    func aRefusedReplanLeavesPlaybackAloneAndReportsFailure() async {
        let transport = ScriptedSubtitleTransport()
        transport.replanError = PlaybackTransportError.validation(message: "The server refused the track.")
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        let model = sessionHarness.model
        let coordinator = sessionHarness.coordinator
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        guard case .activationFailed(let message) = outcome else {
            Issue.record("expected activationFailure, got \(outcome)")
            return
        }
        #expect(message.contains("refused the track"))
        #expect(engine.loadedPlans.isEmpty)
        #expect(model.selectedSubtitle == nil)
        #expect(coordinator.currentPlan?.subtitle.mode == .off)
        #expect(model.positionSeconds == 600)
        #expect(model.stage == .playing)
    }

    @Test
    func aPlanWithoutTheStoredSubtitleIsAnActivationFailure() async {
        let transport = ScriptedSubtitleTransport()
        // The server answers with a plan that does not list the downloaded row.
        transport.replanAnswer = { plan in .playable(plan) }
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        let model = sessionHarness.model
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        guard case .activationFailed = outcome else {
            Issue.record("expected activationFailure, got \(outcome)")
            return
        }
        #expect(model.selectedSubtitle == nil)
    }

    @Test
    func aDownloadForMediaThatStoppedPlayingIsNotApplied() async {
        let transport = ScriptedSubtitleTransport()
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine, fileID: 42)
        let session = sessionHarness.session
        let model = sessionHarness.model
        // The dialog was opened for file 42; the stored row names file 43.
        transport.downloadResponse = StoredSubtitle(id: "777", mediaFileID: "43", provider: "subdl",
                                                    language: "en", format: "srt")
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        guard case .activationFailed = outcome else {
            Issue.record("expected activationFailure, got \(outcome)")
            return
        }
        #expect(transport.replanRequests.isEmpty)
        #expect(model.selectedSubtitle == nil)
    }

    @Test
    func embeddedPGSUsesTheSourceClockAndClearsOnOff() async throws {
        let transport = ScriptedSubtitleTransport()
        transport.fetchSubtitleData = SUPSample.document()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let url = "/stream/session-1/subtitles/0.sup?file_id=42&embedded_stream_index=3"
        let track = try #require(PlaybackContractDecoder.decodeSubtitleTrack([
            "track_id": "file:42:subtitle:0", "combined_index": 0, "source": "embedded",
            "codec": "hdmv_pgs_subtitle", "delivery": "sidecar", "url": url
        ]))
        let session = harness.session
        let plan = try #require(harness.coordinator.currentPlan)
        session.applySubtitleLocally(track, plan: plan)
        await session.subtitleLoadTask?.value
        await session.pgsRenderTask?.value
        #expect(harness.model.pgsFrame?.layers.first?.image.width == 4)
        #expect(harness.model.subtitleCueText == nil)
        session.setSubtitleDelay(1)
        #expect(harness.model.pgsFrame == nil)
        session.updateSubtitleCue(at: 603)
        await session.pgsRenderTask?.value
        #expect(harness.model.pgsFrame?.layers.first?.image.width == 2)
        session.updateSubtitleCue(at: 605)
        #expect(harness.model.pgsFrame == nil)
        session.updateSubtitleCue(at: 601)
        session.applySubtitleLocally(nil, plan: plan)
        await session.pgsRenderTask?.value
        #expect(harness.model.pgsFrame == nil)
        #expect(session.pgsTimeline == nil)
    }

    @Test
    func originalASSIsVisibleAtTheCurrentSourcePosition() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let url = "/stream/session-1/subtitles/0.ass?file_id=42&embedded_stream_index=3"
        transport.fetchSubtitleData = Data(#"""
        [Script Info]
        ScriptType: v4.00+
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:10:00.00,0:10:05.00,Default,,0,0,0,,Ignored
        Dialogue: 0,0:10:00.25,0:10:04.50,Default,,0,0,0,,{\an8\i1}Hello, world!{\i0}\NSecond line
        Dialogue: 0,0:10:00.25,0:10:04.50,Default,,0,0,0,,{\p1}m 0 0 l 10 20
        Dialogue: invalid
        """#.utf8)
        let track = try #require(PlaybackContractDecoder.decodeSubtitleTrack([
            "track_id": "file:42:subtitle:0", "combined_index": 0, "source": "embedded",
            "codec": "ass", "delivery": "sidecar", "url": url
        ]))
        let plan = try #require(harness.coordinator.currentPlan)
        harness.session.applySubtitleLocally(track, plan: plan)
        _ = await harness.session.awaitSubtitleArtifactLoad(of: url)
        let renderer = try #require(harness.session.styledRenderer)
        harness.session.styledTask?.cancel()
        await harness.session.styledTask?.value
        guard case .display(let frame?) = await renderer.render(seconds: 601) else {
            Issue.record("The authored cue did not render")
            return
        }
        #expect(!frame.layers.isEmpty)
        guard case .display(nil) = await renderer.render(seconds: 605) else {
            Issue.record("The authored cue did not clear")
            return
        }
        let original = try #require(transport.fetchSubtitleData)
        let fallback = SubtitleDocument.cues(in: SubtitleDocument.decode(original))
        #expect(fallback.count == 1)
        #expect(fallback.first?.lines == ["Hello, world!", "Second line"])
    }

    @Test
    func hlsSidecarAllowsDelayAndUsesTheEffectiveVersionsAudio() async throws {
        let harness = await makeSession(transport: ScriptedSubtitleTransport(), engine: ScriptedSubtitleEngine())
        let data = try PlaybackContractFixture.hlsRenditionDecision.data()
        let plan = try #require(PlaybackContractDecoder.decodeDecision(data).plan)
        harness.coordinator.adoptReplan(plan)
        let track = try #require(plan.subtitle.inventory.first)
        #expect(track.hlsRendition?.name == "Subtitles")
        harness.session.applySubtitleLocally(track, plan: plan)
        #expect(harness.model.isSubtitleDelaySupported)
        #expect(harness.session.loadedSubtitleKey == track.url)
        harness.session.originalWatch = try WatchState(data: Data("""
        {"versions":[{"file_id":"41","audio_tracks":[{"language":"en"}]},
                     {"file_id":"42","audio_tracks":[{"language":"fr"}]}]}
        """.utf8))
        await harness.session.applyAudioTracks(for: plan)
        #expect(harness.model.audioChoices.first?.language == "fr")
        #expect(harness.model.audioChoices.first?.id == "file:42:audio:0")
    }

    @Test
    func storedReleasesBlockSearchAndLateDownloadWithoutComparingUnrelatedIDs() async throws {
        let result = Self.searchResult
        let transport = ScriptedSubtitleTransport(search: SubtitleSearchResponse(results: [result]))
        let harness = await makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        let session = harness.session
        let stored = StoredSubtitle(id: "777", mediaFileID: "42", provider: result.provider,
                                    language: "en", format: "srt", releaseName: result.releaseName)
        #expect(!stored.matches(result, fileID: "43"))
        #expect(!stored.matches(SubtitleSearchResult(id: "777", provider: result.provider,
            language: "fr", releaseName: result.releaseName), fileID: "42"))
        #expect(!transport.downloadResponse.matches(result, fileID: "42"))
        let first = try await session.search(mediaFileID: "42", languages: ["en"], query: "")
        #expect(first.storedKeys.isEmpty)
        transport.storedRows = [stored]
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        _ = await session.addSubtitle(mediaFileID: "42", result: result, identity: identity)
        #expect(transport.downloads.isEmpty)
        let refreshed = try await session.search(mediaFileID: "42", languages: ["en"], query: "")
        #expect(refreshed.storedKeys.contains(result.uniqueKey))
    }

    @Test
    func searchSendsOnlyTheMediaFileAndLanguageFilters() async throws {
        let transport = ScriptedSubtitleTransport(search: SubtitleSearchResponse(results: [Self.searchResult], warnings: ["partial"]))
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(
            transport: transport, engine: engine,
            scope: ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil))
        let session = sessionHarness.session
        let response = try await session.search(mediaFileID: "42", languages: ["ar"], query: "Interstellar")
        #expect(response.results.count == 1)
        #expect(response.warnings == ["partial"])
        #expect(transport.searches.count == 1)
        #expect(transport.searches.first?.mediaFileID == "42")
        #expect(transport.searches.first?.languages == ["ar"])
    }

    @Test
    func aStaleActivationAgainstAChangedSessionIsRefused() async {
        let transport = ScriptedSubtitleTransport()
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        let model = sessionHarness.model
        let coordinator = sessionHarness.coordinator
        var plan = Self.plan(fileID: 42, position: 600, inventory: [])
        plan = Self.activatedPlan(plan)
        transport.replanPlan = plan
        transport.replanAnswer = { _ in .playable(plan) }
        // The session is replaced while the provider is answering.
        transport.downloadDelay = .milliseconds(80)
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let task = Task { await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity) }
        try? await Task.sleep(for: .milliseconds(30))
        coordinator.beginNewAttempt(attemptID: "attempt-2")
        let outcome = await task.value
        guard case .activationFailed = outcome else {
            Issue.record("expected activationFailure, got \(outcome)")
            return
        }
        #expect(transport.replanRequests.isEmpty)
        #expect(model.selectedSubtitle == nil)
    }

    @Test
    func aSecondRetrievalIsRefusedWhileOneIsInFlight() async {
        let transport = ScriptedSubtitleTransport()
        transport.downloadDelay = .milliseconds(80)
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        transport.replanPlan = Self.plan(fileID: 42, position: 600, inventory: [])
        transport.replanAnswer = { plan in .playable(Self.activatedPlan(plan)) }
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let first = Task { await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity) }
        try? await Task.sleep(for: .milliseconds(20))
        let second = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        guard case .failed = second else {
            Issue.record("expected the second retrieval to be refused, got \(second)")
            return
        }
        _ = await first.value
        #expect(transport.downloads.count == 1)
    }

    @Test
    func aFailedArtifactLoadIsAnActivationFailureNotASuccess() async {
        let transport = ScriptedSubtitleTransport()
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        let model = sessionHarness.model
        let coordinator = sessionHarness.coordinator
        let plan = Self.activatedPlan(Self.plan(fileID: 42, position: 600, inventory: []))
        transport.replanPlan = Self.plan(fileID: 42, position: 600, inventory: [])
        transport.replanAnswer = { _ in .playable(plan) }
        transport.fetchSubtitleError = URLError(.cannotConnectToHost)
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        guard case .activationFailed(let message) = outcome else {
            Issue.record("expected activationFailure, got \(outcome)")
            return
        }
        #expect(message.contains("could not load"))
        // The plan was adopted (the subtitle is selected), so the failure is
        // reported without touching playback.
        #expect(coordinator.currentPlan?.subtitle.trackID == "file:42:subtitle:1")
        #expect(model.stage == .playing)
        #expect(model.positionSeconds == 600)
    }

    @Test
    func anUnplayableStoredTrackIsAnActivationFailure() async {
        let transport = ScriptedSubtitleTransport()
        let engine = ScriptedSubtitleEngine()
        let sessionHarness = await makeSession(transport: transport, engine: engine)
        let session = sessionHarness.session
        let base = Self.plan(fileID: 42, position: 600, inventory: [])
        var plan = Self.activatedPlan(base)
        plan = PlaybackPlan(
            planID: plan.planID, planAttemptKey: plan.planAttemptKey, sessionID: plan.sessionID,
            expiresAt: plan.expiresAt, delivery: plan.delivery, stream: plan.stream, timeline: plan.timeline,
            selectedTracks: plan.selectedTracks, effectiveRecipe: plan.effectiveRecipe, claims: plan.claims,
            subtitle: SubtitleDecision(
                mode: .off, trackID: nil, artifact: nil, embedded: nil, hlsRendition: nil,
                inventory: plan.subtitle.inventory.map { track in
                    SubtitleTrack(trackID: track.trackID, combinedIndex: track.combinedIndex, source: track.source,
                                  codec: track.codec, language: track.language, label: track.label,
                                  isForced: false, isDefault: false, isHearingImpaired: false,
                                  delivery: track.delivery, url: track.url, fontBundleURL: nil, streamIndex: nil,
                                  containerTrackID: nil, isNativelySelectable: false, hlsRendition: nil,
                                  isUnplayable: true, storedSubtitleID: track.storedSubtitleID)
                }),
            subtitleFidelityPolicy: plan.subtitleFidelityPolicy, availableQualities: plan.availableQualities,
            activeQuality: plan.activeQuality, degradationWarnings: plan.degradationWarnings,
            decisionReason: plan.decisionReason, requestedMediaFileID: plan.requestedMediaFileID,
            effectiveMediaFileID: plan.effectiveMediaFileID, source: plan.source, bandwidthLimit: nil,
            mediaTransport: plan.mediaTransport, playbackMethod: nil, adaptationReasons: [])
        transport.replanPlan = base
        transport.replanAnswer = { _ in .playable(plan) }
        let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                             seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await session.addSubtitle(mediaFileID: "42", result: Self.searchResult, identity: identity)
        guard case .activationFailed = outcome else {
            Issue.record("expected activationFailure, got \(outcome)")
            return
        }
    }

    @Test
    func anUploadReportsTheActivatingPhase() async throws {
        let transport = ScriptedSubtitleTransport()
        transport.uploadResponse = StoredSubtitle(id: "888", mediaFileID: "42", provider: "upload", language: "de", format: "srt")
        let engine = ScriptedSubtitleEngine()
        let harness = try await SubtitleBrowseUploadSessionTests.makeHarness(transport: transport, engine: engine)
        let base = try #require(harness.coordinator.currentPlan)
        transport.replanPlan = base
        transport.replanAnswer = { plan in
            .playable(SubtitleBrowseUploadSessionTests.planSelecting(
                plan, storedID: "888", trackIndex: 1, language: "de"))
        }
        var phases: [SubtitleBrowseModel.UploadPhase] = []
        let file = ValidatedSubtitleFile(filename: "Film.de.srt", format: .srt, data: Data("1".utf8), cueCount: 1)
        let identity = SubtitleMediaIdentity(
            mediaFileID: "42", title: "Interstellar", year: 2014,
            seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await harness.session.uploadSubtitle(
            mediaFileID: "42", file: file, identity: identity, progress: { _ in }, phase: { phases.append($0) })
        #expect(outcome == .activated(language: "de"))
        #expect(phases == [.loadingIntoPlayer, .activating])
    }
}

// MARK: - Session test fixtures

extension SubtitleBrowseSessionTests {
    static let capabilities = ClientCapabilities(
        videoEvidence: .platformAttested, audioEvidence: .platformAttested,
        codecsVideo: ["h264"], codecsVideoHardware: ["h264"],
        codecsAudio: ["aac"], containers: ["mp4"], maxResolution: nil,
        hdr: false, hdrDetails: nil, videoDecode: [])
    static let context = ClientPlaybackContext(
        formFactor: "desktop", appVersion: "1", appBuild: "1",
        devicePlatform: "macOS", deviceOSVersion: "15.8",
        output: nil, deliveries: [:])

    static let searchResult = SubtitleSearchResult(
        id: "provider-result-1", provider: "subdl", language: "en", releaseName: "Interstellar.2014.1080p.BluRay",
        format: "srt", score: 95, downloads: 500, hearingImpaired: false)

    /// Builds a session at a mid-film position with a plan whose inventory
    /// holds one external track, so a downloaded subtitle lands after it.
    func makeSession(
        transport: ScriptedSubtitleTransport,
        engine: ScriptedSubtitleEngine,
        scope: ProfileScope? = nil,
        seriesID: String? = nil,
        fileID: Int = 42
    ) async -> SubtitleBrowseSessionHarness {
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Interstellar", subtitle: nil, year: 2014, itemID: "movie:interstellar", seriesID: seriesID)
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: Self.capabilities, playbackContext: Self.context,
            clientFeatures: [], serverFeatures: [])
        session.originalScope = scope ?? ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil)
        session.subtitleClient = transport
        let plan = Self.plan(fileID: fileID, position: 600, inventory: [
            SubtitleTrack(
                trackID: "file:\(fileID):subtitle:0", combinedIndex: 0, source: .external, codec: "subrip",
                language: "fr", label: "French", isForced: false, isDefault: false, isHearingImpaired: false,
                delivery: .sidecar, url: "/api/v2/stream/session-1/subtitles/0?file_id=\(fileID)",
                fontBundleURL: nil, streamIndex: nil, containerTrackID: nil, isNativelySelectable: false,
                hlsRendition: nil, isUnplayable: false)
        ])
        transport.replanPlan = plan
        coordinator.beginNewAttempt(attemptID: "attempt-1")
        coordinator.adoptReplan(plan)
        model.update(plan: plan)
        model.update(positionSeconds: 600)
        coordinator.notePlayerPosition(600)
        model.update(wantsToPlay: true)
        model.update(stage: .playing)
        return SubtitleBrowseSessionHarness(session: session, model: model, coordinator: coordinator)
    }

    static func plan(fileID: Int, position: Double, inventory: [SubtitleTrack], audio: TrackIdentity? = nil, key: String = "v3:initial") -> PlaybackPlan {
        PlaybackPlan(
            planID: key == "v3:initial" ? "plan:1" : "plan:2", planAttemptKey: key, sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: .originalHTTP,
            stream: PlaybackStream(url: "/stream/session-1", protocolName: "http_progressive",
                                   container: "mkv", mimeType: "video/x-matroska",
                                   headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: position, streamOriginSeconds: 0,
                playerStartSeconds: position, timelineOffsetSeconds: 0,
                canSeekAnywhere: true, seekRestoration: .playerPosition,
                seekWindowStartSeconds: nil, seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: audio, subtitle: nil),
            effectiveRecipe: nil, claims: nil,
            subtitle: SubtitleDecision(mode: .off, trackID: nil, artifact: nil, embedded: nil,
                                       hlsRendition: nil, inventory: inventory),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [], activeQuality: nil, degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: fileID, effectiveMediaFileID: fileID,
            source: nil, bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }

    private static func activatedPlan(_ plan: PlaybackPlan) -> PlaybackPlan {
        var inventory = plan.subtitle.inventory
        inventory.append(SubtitleTrack(
            trackID: "file:42:subtitle:1", combinedIndex: 1, source: .downloaded, codec: "subrip",
            language: "en", label: "Interstellar.2014.1080p.BluRay", isForced: false, isDefault: false,
            isHearingImpaired: false, delivery: .sidecar,
            url: "/api/v2/stream/session-1/subtitles/1?file_id=42&downloaded_subtitle_id=777",
            fontBundleURL: nil, streamIndex: nil, containerTrackID: nil, isNativelySelectable: false,
            hlsRendition: nil, isUnplayable: false, storedSubtitleID: "777"))
        return PlaybackPlan(
            planID: "plan:2", planAttemptKey: "v3:initial", sessionID: plan.sessionID,
            expiresAt: plan.expiresAt, delivery: plan.delivery, stream: plan.stream,
            timeline: plan.timeline, selectedTracks: plan.selectedTracks,
            effectiveRecipe: plan.effectiveRecipe, claims: plan.claims,
            subtitle: SubtitleDecision(
                mode: .render, trackID: "file:42:subtitle:1",
                artifact: SubtitleArtifact(
                    url: "/api/v2/stream/session-1/subtitles/1?file_id=42&downloaded_subtitle_id=777",
                    format: "vtt", mimeType: "text/vtt", timingOriginSeconds: 0),
                embedded: nil, hlsRendition: nil, inventory: inventory),
            subtitleFidelityPolicy: plan.subtitleFidelityPolicy,
            availableQualities: plan.availableQualities, activeQuality: plan.activeQuality,
            degradationWarnings: plan.degradationWarnings, decisionReason: "subtitle_track_changed",
            requestedMediaFileID: plan.requestedMediaFileID, effectiveMediaFileID: plan.effectiveMediaFileID,
            source: plan.source, bandwidthLimit: plan.bandwidthLimit, mediaTransport: plan.mediaTransport,
            playbackMethod: plan.playbackMethod, adaptationReasons: plan.adaptationReasons)
    }

    /// The definitive flow: choosing a result downloads it through Silo, asks
    /// the server for a plan naming the stored track, activates it in place
    /// (no reload, no seek) and reports the activation.
}
