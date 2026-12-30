import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Astrid

@MainActor
struct AudiobookTests {
    @Test(arguments: [false, true])
    func miniPlayerFeedbackRespectsDisabledAndPressedStates(playback: Bool) {
        func feedback(enabled: Bool = true, hovered: Bool = false, pressed: Bool = false) -> MiniPlayerFeedback {
            MiniPlayerFeedback(playback: playback, enabled: enabled, hovered: hovered, pressed: pressed)
        }
        let rest = feedback()
        let hover = feedback(hovered: true)
        #expect(rest.fill == (playback ? AstridTokens.textPrimary : .clear))
        #expect(hover.fill == (playback ? AstridTokens.accentText : AstridTokens.accentSoft))
        #expect(hover.foreground == (playback ? AstridTokens.background : AstridTokens.accentText))
        let pressed = feedback(hovered: true, pressed: true)
        #expect(pressed.fill != hover.fill)
        #expect(pressed.foreground == AstridTokens.accentContrast)
        let disabled = feedback(enabled: false, hovered: true, pressed: true)
        #expect(disabled.fill == rest.fill)
        #expect(disabled.foreground == rest.foreground)
    }

    @Test func chapterClipboardUsesFullTitleAndBookTime() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let title = String(repeating: "MiXeD Case ", count: 100)
        let chapter = AudiobookTimeline.Chapter(title: title, start: 90061, duration: nil)
        #expect(ChapterCopyField.title.copy(chapter, index: 1, to: board))
        #expect(board.string(forType: .string) == title)
        #expect(ChapterCopyField.timestamp.copy(chapter, index: 1, to: board))
        #expect(board.string(forType: .string) == "25:01:01")
        let unnamed = AudiobookTimeline.Chapter(title: "", start: 0, duration: nil)
        #expect(ChapterCopyField.title.text(for: unnamed, index: 2) == "Chapter 3")
        #expect(ChapterCopyField.timestamp.text(for: unnamed, index: 2) == "0:00")
    }

    @Test func listeningDurationKeepsTotalHoursAndOmitsUnavailableValues() {
        for value: Double? in [nil, 0, -1, .nan, .infinity, .greatestFiniteMagnitude] {
            #expect(L10nFormat.listeningDuration(value) == nil)
        }
        #expect(L10nFormat.listeningDuration(0.5) == "1 sec")
        #expect(L10nFormat.listeningDuration(59) == "59 sec")
        #expect(L10nFormat.listeningDuration(60) == "1 min")
        #expect(L10nFormat.listeningDuration(3599) == "59 min")
        #expect(L10nFormat.listeningDuration(3600) == "1 hr")
        #expect(L10nFormat.listeningDuration(3660) == "1 hr 1 min")
        #expect(L10nFormat.listeningDuration(30027) == "8 hr 20 min")
        #expect(L10nFormat.listeningDuration(90060) == "25 hr 1 min")
    }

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
        let payload = WebAudiobookDetail(book)
        #expect(payload.durationLabel == "5 min")
        #expect(payload.remainingLabel == "2 min")
        #expect(payload.chapterElapsed == 5)
        #expect(payload.chapterProgress == 0.0625)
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

    @Test func chapterResumeStaysInsideTheRequestedChapter() throws {
        let watch = try WatchState(data: Data(#"""
        {"type":"audiobook","content_id":"book","versions":[
         {"file_id":"41","duration_seconds":120,"chapters":[{"start_seconds":0}]},
         {"file_id":"42","duration_seconds":180,"chapters":[{"start_seconds":0}]}]}
        """#.utf8))
        for (position, expected) in [(125.0, 125.0), (119, 120), (300, 120)] {
            let start = try watch.openingPosition(
                chapter: 1, resumeChapter: true, serverResume: position, localAuthoritative: false, fallback: nil)
            #expect(start == expected)
            let (file, offset) = try watch.bookOpening(position: start, fileID: nil)
            #expect(file.fileID == 42)
            #expect(offset == expected - 120)
        }
    }

    @Test func chapterMenuReflectsTransportAndTimerState() throws {
        let book = try #require(AudiobookTimeline([.init(id: 1, duration: 180, chapters: [
            PlaybackChapter(id: 0, title: "One", start: 0), PlaybackChapter(id: 1, title: "Two", start: 60)
        ])]))
        let model = PlayerModel(title: "Dune", subtitle: nil, itemID: "book")
        let stage = PlaybackStage()
        func actions(_ index: Int, unavailable: Bool = false) -> [AstridMenuRowModel] {
            ChapterMenu(book: book, current: 0, unavailable: unavailable, stage: stage, model: model,
                        frames: [:], size: .zero, target: .constant(index)).rows(for: index)
        }
        #expect(actions(1).map(\.icon) == [.play, .copy, .clock])
        #expect(actions(1).map(\.id) == ["play", "title", "timestamp"])
        #expect(actions(0).map(\.id) == ["play", "stop", "title", "timestamp"])
        model.update(wantsToPlay: false)
        #expect(actions(0).map(\.id) == ["resume", "play", "stop", "title", "timestamp"])
        #expect(actions(0, unavailable: true).map(\.icon) == [.play, .arrowCounterClockwise, .timer, .copy, .clock])
        #expect(actions(0, unavailable: true).filter(\.isEnabled).map(\.id) == ["title", "timestamp"])
        try #require(actions(0).first { $0.id == "stop" }).action()
        #expect(stage.listeningTimer.chapterEnd == 60)
        #expect(actions(0).first { $0.id == "cancel" }?.icon == .xmark)
        try #require(actions(0).first { $0.id == "cancel" }).action()
        #expect(stage.listeningTimer.chapterEnd == nil)
        var pauses = 0
        model.onPause = { pauses += 1 }
        model.update(wantsToPlay: true)
        stage.listeningTimer.untilChapterEnds(at: 60)
        for time in [59.9, 60, 61] { stage.listeningTimer.check(position: time, model: model) }
        #expect(pauses == 1)
    }

    @Test func chapterBoundariesPreserveTheOriginalTitleAndHandleLargeBooks() throws {
        let title = String(repeating: "iNTERlude", count: 120)
        let chapters = (1...2000).map { index in
            PlaybackChapter(id: index, title: index == 1 ? "   " : title, start: Double(index) * 10)
        }
        let book = try #require(AudiobookTimeline([.init(id: 1, duration: 20100, chapters: chapters)]))
        #expect(book.chapterIndex(at: .nan) == nil)
        #expect(book.chapterIndex(at: 9.99) == nil)
        #expect(book.chapterIndex(at: 10) == 0)
        #expect(book.chapterName(0) == "Chapter 1")
        #expect(book.chapterIndex(at: 19999.9) == 1998)
        #expect(book.chapterIndex(at: 20000) == 1999)
        #expect(book.chapterName(1999) == title)
    }

    @Test func preparationKeepsTheRequestedChapterBeforeNegotiation() throws {
        let watch = try WatchState(data: Data(#"""
        {"type":"audiobook","content_id":"book","title":"Dune","versions":[
          {"file_id":"42","duration_seconds":100,"chapters":[{"start_seconds":0},{"start_seconds":45}]}]}
        """#.utf8))
        let stage = PlaybackStage()
        defer { stage.stop() }
        let loading = stage.prepare(watch: watch, itemID: "book", bookPosition: 45)
        #expect(stage.currentRequest == nil)
        #expect(loading.preparingBook?.chapterIndex(at: loading.positionSeconds) == 1)
        #expect(loading.stage == .connecting)
        stage.stop()
        #expect(stage.model == nil)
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
        let payload = WebAudiobookDetail(book)
        #expect(payload.durationLabel == nil && payload.remainingLabel == nil)
        #expect(payload.chapterElapsed == nil && payload.chapterProgress == nil)
    }
}

extension PlaybackStartingTests {
    // Silo checks the source container in both the flat inventory and the
    // original delivery. Audio codec support alone leaves no playable route.
    @Test(arguments: [("mp3", "mp3"), ("flac", "flac"), ("aac", "aac"), ("wav", "pcm_s16le")])
    func audiobookOriginalDelivery(container: String, codec: String) async throws {
        let watch = try WatchState(data: Data("""
        {"type":"audiobook","content_id":"book","versions":[
          {"file_id":"42","container":"\(container)","codec_audio":"\(codec)","duration_seconds":120}]}
        """.utf8))
        let probe = PlaybackCapabilityProbe(
            decoder: .measure(), output: PlaybackOutput(hdrDetails: nil, display: nil),
            appVersion: "1", appBuild: "1", hlsEnabled: true, aetherAvailable: true)
        let starter = PlaybackStarter(client: FakePlaybackClient(watch: watch, capabilities: Self.capabilities))
        let request = try await starter.prepare(
            itemID: "book", scope: Self.scope, attemptID: "attempt-abcdefgh", capabilitiesProbe: probe)
        let direct = try #require(request.startRequest.playbackContext.deliveries["original_http"])
        #expect(request.startRequest.capabilities.containers.contains(container))
        #expect(direct.enabled)
        #expect(direct.containers.contains(container))
        #expect(direct.audioDecodeCodecs.contains(codec))
        #expect(AetherPlaybackEngine.supports(container))
    }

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
        #expect(!part.wantsToPlay)
        let play = try #require(current.bookSeekTarget(in: book, to: 120, play: true))
        #expect(play.fileID == 42)
        #expect(play.position == 0)
        #expect(play.wantsToPlay)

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
