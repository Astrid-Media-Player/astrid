//
//  PlaybackSourceAgnosticTitleTests.swift
//  AstridTests
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PlaybackSourceAgnosticTitleTests {
    private func seedMovieDownload(_ harness: SourceAgnosticHarness) throws {
        let manifest = try downloadTestManifest(
            downloadID: "dl-movie", contentID: "movie:heat", title: "Heat",
            expectedBytes: 12, type: "movie")
        let entry = DownloadEntry(
            id: "dl-movie", contentID: "movie:heat", episodeID: nil, status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: harness.baseURL.absoluteString, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        record.durationSeconds = 120
        record.fileSize = 12
        record.bytesDownloaded = 12
        harness.controller.modelContext.insert(record)
        try harness.controller.modelContext.save()
        try harness.store.ensureDirectory(
            serverURL: harness.baseURL.absoluteString, profileID: "p1", downloadID: "dl-movie")
        try harness.store.writeManifest(
            manifest.raw, serverURL: harness.baseURL.absoluteString, profileID: "p1",
            downloadID: "dl-movie")
        let mediaURL = harness.store.mediaURL(
            serverURL: harness.baseURL.absoluteString, profileID: "p1",
            downloadID: "dl-movie", fileName: "media.mp4")
        try Data("0123456789ab".utf8).write(to: mediaURL)
        harness.manager.reloadLocal()
    }

    @Test
    func titlePlayFromServerOverridesLocalDefaultAndAutomaticStaysLocal() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedMovieDownload(harness)
        let movieJSON = #"""
        {"content_id":"movie:heat","type":"movie","title":"Heat","year":1995,
         "genres":[],"status":"matched","cast":[],"crew":[],"versions":[{"file_id":"42"}],
         "ratings":{},"subtitles":[],
         "user_state":{"played":false,"is_favorite":false,"in_watchlist":false}}
        """#
        let model = TitleDetailModel(
            client: TitleStub(movie: Data(movieJSON.utf8)), itemID: "movie:heat",
            scope: { PlaybackStartingTests.scope },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) })
        await model.load()
        harness.controller.titleModels["movie:heat"] = model
        let watch = try WatchState(data: PlaybackStartingTests.watchDocument(
            fileIDs: ["42"], position: 600, duration: 7200))
        let client = SourceAgnosticPlaybackClient(watchByItem: ["movie:heat": watch])
        harness.controller.playback.playbackStartClient = client
        harness.controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { started.append($0) }

        _ = try await harness.controller.handleTitlePlay([
            "itemID": .string("movie:heat"), "target": .string("primary"),
            "source": .string("server")
        ])
        await waitUntil { harness.log.names(WebBridgeEvents.resume).count == 1 }
        let serverPrompt = try #require(harness.controller.resumePrompt)
        #expect(serverPrompt.itemID == "movie:heat")
        #expect(serverPrompt.offlineDownloadID == nil)
        #expect(serverPrompt.position == 600)
        #expect(client.watchItems == ["movie:heat"])
        #expect(started.isEmpty)

        // Automatic title Play resolves the downloaded movie locally without
        // another server watch-state read or a resume prompt.
        _ = try await harness.controller.handleTitlePlay([
            "itemID": .string("movie:heat"), "target": .string("primary")
        ])
        await waitUntil { started.count == 1 }
        #expect(started.first?.isOfflinePlayback == true)
        #expect(started.first?.itemID == "movie:heat")
        #expect(harness.controller.resumePrompt == nil)
        #expect(client.watchItems == ["movie:heat"])
    }
}
