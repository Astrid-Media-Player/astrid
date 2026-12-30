//
//  PlaybackControlEventTests.swift
//  AstridTests
//
//  Markers and subtitles that change on the server during playback
//  (`internal/playback/realtime.go`, `docs/subtitles-api.md`).
//

@testable import Astrid
import Foundation
import Testing

@MainActor
struct PlaybackControlEventTests {
    private func event(_ name: String, _ payload: String) throws -> PlaybackControl.Frame {
        try #require(PlaybackControl.Frame.decode(Data("""
        {"type":"event","name":"\(name)","session_id":"session-1","payload":\(payload)}
        """.utf8)))
    }

    private func subtitle(ordinal: Int, stored: Int = 7, file: Int = 42) throws -> PlaybackControl.Frame {
        try event("subtitle_ready", """
        {"session_id":"session-1","file_id":\(file),"subtitle_id":\(stored),"language":"fr","label":"Added",
         "track":{"track_id":"file:42:subtitle:\(ordinal)","combined_index":\(ordinal),"source":"downloaded",
          "codec":"subrip","language":"fr","label":"Added","delivery":"sidecar",
          "url":"/api/v2/stream/session-1/subtitles/\(ordinal)","stored_subtitle_id":\(stored)}}
        """)
    }

    private func makeSession(
        _ transport: ScriptedSubtitleTransport = ScriptedSubtitleTransport()
    ) async throws -> SubtitleBrowseSessionHarness {
        let harness = await SubtitleBrowseSessionTests().makeSession(
            transport: transport, engine: ScriptedSubtitleEngine())
        harness.session.originalWatch = try WatchState(data: Data(#"""
        {"content_id":"e","type":"episode","versions":[
          {"file_id":"42","marker_segments":[{"kind":"intro","start_seconds":590,"end_seconds":650}]},
          {"file_id":"43"}]}
        """#.utf8))
        harness.session.adoptMarkers()
        return harness
    }

    // MARK: - Markers

    @Test
    func correctedMarkersReplaceTheOnesOfTheirFile() async throws {
        let harness = try await makeSession()
        #expect(harness.model.skipper.markers.map(\.end) == [650])

        #expect(try await harness.session.handleControl(event("markers_updated", """
        {"file_id":42,"intro":{"start":600,"end":660},"credits":null,"recap":null,"preview":null,"marker_segments":[
          {"kind":"intro","start_seconds":600,"end_seconds":660},{"kind":"recap","start_seconds":0,"end_seconds":20}]}
        """)))
        #expect(harness.model.skipper.markers.map(\.kind) == [.recap, .intro])
        #expect(harness.model.skipper.markers.map(\.end) == [20, 660])

        // Another version's markers wait until it plays.
        #expect(try await harness.session.handleControl(event("markers_updated", """
        {"file_id":43,"marker_segments":[{"kind":"intro","start_seconds":1,"end_seconds":9}]}
        """)))
        #expect(harness.model.skipper.markers.map(\.end) == [20, 660])
        #expect(harness.session.originalWatch?.version(43)?.markers.map(\.end) == [9])
    }

    @Test
    func singleRangesAreReadWithoutTheCompleteList() async throws {
        let harness = try await makeSession()
        #expect(try await harness.session.handleControl(event("markers_updated", """
        {"file_id":42,"intro":null,"credits":{"start":900,"end":950},"marker_segments":null}
        """)))
        #expect(harness.model.skipper.markers.map(\.kind) == [.credits])
    }

    @Test
    func removedMarkersTakeTheirButtonWithThem() async throws {
        let harness = try await makeSession()
        harness.session.evaluateMarkers(at: 600)
        #expect(harness.model.skipper.offer?.kind == .intro)

        #expect(try await harness.session.handleControl(event("markers_updated", #"{"file_id":42,"marker_segments":[]}"#)))
        harness.session.evaluateMarkers(at: 601)
        #expect(harness.model.skipper.offer == nil)
    }

    // MARK: - Subtitles

    @Test
    func anAddedSubtitleJoinsTheMenuUnselected() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = try await makeSession(transport)
        let next = PlayerSession.nextDownloadedOrdinal(
            in: try #require(harness.coordinator.currentPlan).subtitle.inventory)
        let selected = harness.model.selectedSubtitle

        // Silo announces a duplicate again.
        for _ in 0 ..< 2 { #expect(try await harness.session.handleControl(subtitle(ordinal: next))) }

        #expect(harness.model.subtitleChoices.filter { $0.track.storedSubtitleID == "7" }.count == 1)
        #expect(harness.model.subtitleChoices.last?.title == "French · Added")
        #expect(harness.coordinator.currentPlan == harness.model.plan)
        #expect(harness.model.selectedSubtitle == selected)
        #expect(transport.replanRequests.isEmpty)
    }

    @Test
    func aSubtitleThatDoesNotFitTheListAsksForANewPlan() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = try await makeSession(transport)
        let plan = try #require(harness.coordinator.currentPlan)
        transport.replanAnswer = { _ in .playable(plan) }

        #expect(try await harness.session.handleControl(subtitle(ordinal: 0)))
        await harness.session.replanTask?.value
        #expect(try await harness.session.handleControl(event("subtitle_ready", #"{"file_id":42,"subtitle_id":8}"#)))
        await harness.session.replanTask?.value

        #expect(transport.replanRequests.map(\.operation) == [.trackChange, .trackChange])
        #expect(harness.model.plan == plan)
    }

    @Test
    func aSubtitleOfAnotherFileIsIgnored() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = try await makeSession(transport)
        let plan = harness.model.plan
        #expect(try await harness.session.handleControl(subtitle(ordinal: 1, file: 43)) == false)
        #expect(harness.model.plan == plan)
        #expect(transport.replanRequests.isEmpty)
    }
}
