import Foundation
import Testing

@testable import Astrid

@MainActor
struct AudiobookTests {
    @Test
    func groupedLibraryUsesProfileCatalogAndCursor() async throws {
        // list_audiobook_groups_ok.json, with a shortened opaque cursor.
        let sent = try await WireRecorder.capture(response: .json(200, #"""
        {"items":[{"name":"Frank Herbert","item_count":3,"total_duration_seconds":7200,
          "in_progress_count":0,"finished_count":0,"poster_urls":[]}],
          "page":{"next_cursor":"next","has_more":true},"total":2,"total_exact":true}
        """#)) { client, scope in
            let groups = try await client.audiobookGroups(
                AudiobookGroupQuery(libraryID: "7", axis: .author, sort: .count, search: "Frank", cursor: "previous"), scope: scope)
            #expect(groups.items.first?.name == "Frank Herbert")
            #expect(groups.items.first?.duration == 7200)
            #expect(groups.page.nextCursor == "next")
        }
        #expect(sent.url.path == "/api/v2/catalog/audiobook-groups")
        let fields = URLComponents(url: sent.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(fields.contains(URLQueryItem(name: "group_by", value: "author")))
        #expect(fields.contains(URLQueryItem(name: "cursor", value: "previous")))
        #expect(fields.contains(URLQueryItem(name: "library_id", value: "7")))
    }

    @Test
    func detailUsesBookTimeAcrossFilesAndNarrations() throws {
        let data = Data(#"""
        {"type":"audiobook","content_id":"book","title":"Dune",
         "audiobook":{"authors":[{"name":"Frank Herbert"}],"narrators":[{"name":"Simon Vance"}],
          "other_narrations":[{"content_id":"other","narrators":["Scott Brick"]}]},
         "user_data":{"position_seconds":125,"duration_seconds":300,"played":false,"is_in_progress":true},
         "versions":[{"file_id":"41","duration":120,"chapters":[{"start_seconds":0,"title":"One"}]},
          {"file_id":"42","duration":180,"chapters":[{"start_seconds":0},{"start_seconds":80,"title":"Three"}]}]}
        """#.utf8)
        let title = try JSONDecoder().decode(TitleDetail.self, from: data)
        let book = try #require(title.audiobook)
        #expect(book.authors == ["Frank Herbert"])
        #expect(book.narrators == ["Simon Vance"])
        #expect(book.narrations.first?.id == "other")
        #expect(book.currentChapter == 1)
        #expect(book.remaining == 175)
        #expect(book.chapters.map(\.start) == [0, 120, 200])
        #expect(book.chapters.map(\.duration) == [120, 80, 100])
        #expect(book.chapters[1].title.isEmpty)
    }

    @Test
    func listeningResumeHonoursCompletionAndExplicitChapterJumps() throws {
        let watch = try WatchState(data: Data(#"""
        {"type":"audiobook","content_id":"book","user_data":{"played":true,"position_seconds":30},
         "versions":[{"file_id":"41","duration_seconds":90,"chapters":[{"start_seconds":30}]}]}
        """#.utf8))
        #expect(watch.savedResumePosition == nil)
        #expect(try watch.openingPosition(chapter: 0, serverResume: 75, localAuthoritative: false, fallback: nil) == 30)
        #expect(try watch.openingPosition(chapter: nil, serverResume: 75, localAuthoritative: false, fallback: nil) == 65)
        #expect([9, 10, 60, 600, 3600].map(AudiobookTimeline.rewind) == [0, 3, 10, 20, 30])
    }

    @Test
    func differentSpeedsForVideoAndListening() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let video = PlayerSpeedStore(defaults: defaults)
        let book = PlayerSpeedStore(defaults: defaults, audiobook: true)
        book.save(speed: 1.5)
        #expect(book.speed == 1.5)
        #expect(video.speed == 1)
    }

    @Test
    func unknownDurationCannotMisplaceAnotherFile() throws {
        #expect(AudiobookTimeline([.init(id: 1, duration: nil), .init(id: 2, duration: 60)]) == nil)
        #expect(AudiobookTimeline([.init(id: 1, duration: 30), .init(id: 1, duration: 30)]) == nil)
        let timeline = try #require(AudiobookTimeline([.init(id: 2, duration: 120), .init(id: 1, duration: 60)]))
        #expect(timeline.next(after: 2)?.fileID == 1)
        #expect(timeline.part(at: 120)?.fileID == 1)
        #expect(timeline.part(at: 180) == nil)
        #expect(timeline.part(at: -1) == nil)
        #expect(timeline.part(at: .nan) == nil)
        let data = Data(#"{"type":"audiobook","content_id":"book","versions":[{"file_id":"1"}]}"#.utf8)
        let title = try JSONDecoder().decode(TitleDetail.self, from: data)
        let book = try #require(title.audiobook)
        #expect(book.playable && book.chapters.isEmpty && book.authors.isEmpty)
        #expect(book.duration == nil)
    }
}

extension PlaybackStartingTests {
    @Test
    func audiobookStartsInTheCorrectFileAndKeepsTheBookClockOutOfSessionProgress() async throws {
        let watch = try WatchState(data: Data(#"""
        {"type":"audiobook","content_id":"book","title":"Dune",
         "user_data":{"position_seconds":125,"duration_seconds":300,"played":false},
         "versions":[{"file_id":"41","duration_seconds":120},{"file_id":"42","duration_seconds":180}]}
        """#.utf8))
        let starter = PlaybackStarter(client: FakePlaybackClient(watch: watch, capabilities: Self.capabilities))
        let request = try await starter.prepare(
            itemID: "book", scope: Self.scope, attemptID: "attempt-abcdefgh", capabilitiesProbe: Self.probe)
        #expect(request.startRequest.fileID == 42)
        #expect(request.startRequest.startPositionSeconds == 5)
        #expect(request.startRequest.progressPersistence == .client)
        #expect(request.startRequest.qualityPreference == "original")
        let restart = try await starter.prepare(
            itemID: "book", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe, startPosition: 0)
        #expect(restart.startRequest.fileID == 41)
        #expect(restart.startRequest.startPositionSeconds == 0)
    }

    @MainActor @Test
    func pausedBookSeekAcrossFilesLoadsWithoutPlaying() async throws {
        let watch = try WatchState(data: Data(#"""
        {"type":"audiobook","content_id":"book","title":"Dune",
         "versions":[{"file_id":"41","duration_seconds":120},{"file_id":"42","duration_seconds":180}]}
        """#.utf8))
        let book = try #require(watch.audiobookTimeline)
        let current = PlayerModel(title: "Dune", subtitle: nil, itemID: "book")
        current.update(positionSeconds: 119)
        current.update(wantsToPlay: false)
        let part = try #require(current.bookSeekTarget(in: book, to: current.positionSeconds + 6))
        #expect(part.fileID == 42)
        #expect(part.position == 5)

        let starter = PlaybackStarter(client: FakePlaybackClient(watch: watch, capabilities: Self.capabilities))
        let request = try await starter.prepare(
            itemID: "book", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe, startPosition: part.position, positionFileID: part.fileID)
        let stage = PlaybackStage()
        let model = stage.makeModel(for: request, part: part)
        let transport = ReacquireTransport()
        transport.effectiveFileID = part.fileID
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let session = PlayerSession(
            model: model, engine: router,
            coordinator: PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: Self.scope.baseURL),
            nowPlaying: PlayerNowPlaying(), installationID: "install-1", transport: transport,
            capabilities: request.startRequest.capabilities, playbackContext: request.startRequest.playbackContext)
        defer { session.finish() }
        session.originalWatch = watch
        await session.begin(request: request.startRequest)
        #expect(engine.loadedPlans.count == 1)
        #expect(!model.wantsToPlay)
        #expect(!engine.playing)

        let automatic = NextPart(fileID: 42, tracks: nil)
        #expect(stage.makeModel(for: request, part: automatic).wantsToPlay)
    }
}
