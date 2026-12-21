//
//  SubtitleBrowseRankingTests.swift
//  AstridTests
//
//  Result ranking, duplicate marking, dialog memory and token safety.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Ranking, duplicates, memory and session safety

struct SubtitleResultRankingTests {
    private let identity = SubtitleMediaIdentity(
        mediaFileID: "42", title: "Interstellar", year: 2014, seriesTitle: nil,
        seasonNumber: nil, episodeNumber: nil,
        releaseTokens: ["1080p", "bluray", "x264"], edition: nil, container: "mkv")

    @Test
    func releaseHintsComeFromThePlayingFilename() {
        let hints = SubtitleTitleParser.releaseHints(for: "/Movies/Interstellar (2014)/Interstellar.2014.1080p.BluRay.x264-AMIABLE.mkv")
        #expect(hints.tokens.contains("1080p"))
        #expect(hints.tokens.contains("bluray"))
        #expect(hints.tokens.contains("x264"))
        #expect(!hints.tokens.contains("interstellar"))
        let extended = SubtitleTitleParser.releaseHints(for: "/Movies/Film/Film.2014.Extended.1080p.BluRay.mkv")
        #expect(extended.edition == "extended")
    }

    @Test
    func exactReleaseMatchFloatsAboveApproximate() {
        let approximate = SubtitleSearchResult(id: "a", provider: "subdl", language: "en",
                                               releaseName: "Interstellar 2014 720p WEB-DL", format: "srt", score: 99)
        let exact = SubtitleSearchResult(id: "b", provider: "subdl", language: "en",
                                         releaseName: "Interstellar.2014.1080p.BluRay.x264-AMIABLE", format: "srt", score: 60)
        let ranked = SubtitleResultRanking.rank([approximate, exact], for: identity)
        #expect(ranked.map(\.result.id) == ["b", "a"])
        #expect(ranked[0].isExactReleaseMatch)
        #expect(!ranked[1].isExactReleaseMatch)
    }

    @Test
    func approximateMatchIsNotAnExactMatch() {
        // Missing a token the file has → approximate; the file's tokens are not a subset.
        let partial = SubtitleSearchResult(id: "a", provider: "subdl", language: "en",
                                           releaseName: "Interstellar 1080p", format: "srt")
        let otherCodec = SubtitleSearchResult(id: "b", provider: "subdl", language: "en",
                                              releaseName: "Interstellar 1080p WEB-DL x264", format: "srt")
        let exact = SubtitleSearchResult(id: "c", provider: "subdl", language: "en",
                                         releaseName: "Interstellar 1080p BluRay x264", format: "srt")
        #expect(!SubtitleResultRanking.isExactReleaseMatch(result: partial, identity: identity))
        #expect(!SubtitleResultRanking.isExactReleaseMatch(result: otherCodec, identity: identity))
        #expect(SubtitleResultRanking.isExactReleaseMatch(result: exact, identity: identity))
    }

    @Test
    func noReleaseHintsMeansNoExactClaim() {
        let plain = SubtitleMediaIdentity(mediaFileID: "1", title: "Film", year: nil, seriesTitle: nil,
                                          seasonNumber: nil, episodeNumber: nil)
        let result = SubtitleSearchResult(id: "a", provider: "subdl", language: "en",
                                          releaseName: "Film.1080p.BluRay.x264")
        #expect(!SubtitleResultRanking.isExactReleaseMatch(result: result, identity: plain))
    }

    @Test
    func editionMismatchIsNotAnExactMatch() {
        let extendedIdentity = SubtitleMediaIdentity(
            mediaFileID: "42", title: "Film", year: 2014, seriesTitle: nil, seasonNumber: nil,
            episodeNumber: nil, releaseTokens: ["1080p", "bluray"], edition: "extended")
        let theatrical = SubtitleSearchResult(id: "a", provider: "subdl", language: "en",
                                              releaseName: "Film.2014.1080p.BluRay")
        let extended = SubtitleSearchResult(id: "b", provider: "subdl", language: "en",
                                            releaseName: "Film.2014.Extended.1080p.BluRay")
        #expect(!SubtitleResultRanking.isExactReleaseMatch(result: theatrical, identity: extendedIdentity))
        #expect(SubtitleResultRanking.isExactReleaseMatch(result: extended, identity: extendedIdentity))
    }

    @Test
    func duplicatesAreMarkedNotDropped() {
        let first = SubtitleSearchResult(id: "a", provider: "subdl", language: "en",
                                         releaseName: "Film.2014.1080p.BluRay.x264", format: "srt", score: 90)
        let dup = SubtitleSearchResult(id: "b", provider: "subsource", language: "en",
                                       releaseName: "film 2014 1080p bluray x264", format: "srt", score: 80)
        let sdh = SubtitleSearchResult(id: "c", provider: "subdl", language: "en",
                                       releaseName: "Film.2014.1080p.BluRay.x264", format: "srt", score: 70,
                                       hearingImpaired: true)
        let ranked = SubtitleResultRanking.rank([first, dup, sdh], for: identity)
        #expect(ranked.count == 3)
        #expect(ranked[0].duplicateOfKey == nil)
        #expect(ranked[1].duplicateOfKey == first.uniqueKey)
        // SDH differs in the hearing-impaired flag, so it is not a duplicate.
        #expect(ranked[2].duplicateOfKey == nil)
    }

    @Test
    func resultsWithoutAReleaseNameAreNeverDuplicates() {
        let firstResult = SubtitleSearchResult(id: "a", provider: "p1", language: "en", releaseName: "")
        let secondResult = SubtitleSearchResult(id: "b", provider: "p2", language: "en", releaseName: "")
        let ranked = SubtitleResultRanking.rank([firstResult, secondResult], for: identity)
        #expect(ranked.allSatisfy { $0.duplicateOfKey == nil })
    }
}

@MainActor
struct SubtitleBrowseMemoryAndTokenTests {
    private let identity = SubtitleMediaIdentity(mediaFileID: "42", title: "Interstellar", year: 2014,
                                                 seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
    private let scope = ProfileScope(baseURL: URL(string: "https://silo.example.com")!, accessToken: "t", profileID: "p1", profileToken: nil)

    @Test
    func reopeningForTheSameMediaKeepsTheQueryAndLanguage() {
        let memory = SubtitleBrowseMemory()
        let actor = FakeBrowseActor()
        let first = SubtitleBrowseModel(identity: identity, actor: actor, model: nil, memory: memory, memoryScope: scope)
        first.queryText = "My Custom Query"
        first.setLanguage(SubtitleBrowseModel.LanguageFilter(tag: "fr"))
        first.search()
        // A fresh model for the same media (dialog reopened).
        let reopened = SubtitleBrowseModel(identity: identity, actor: actor, model: nil, memory: memory, memoryScope: scope)
        #expect(reopened.queryText == "My Custom Query")
        #expect(reopened.language == SubtitleBrowseModel.LanguageFilter(tag: "fr"))
    }

    @Test
    func reopeningWithoutAnExplicitPickFollowsSilosPreferredLanguage() async {
        let memory = SubtitleBrowseMemory()
        let actor = FakeBrowseActor()
        let first = SubtitleBrowseModel(
            identity: identity, actor: actor, model: nil, memory: memory, memoryScope: scope,
            defaultLanguage: SubtitleBrowseModel.LanguageFilter(tag: "en"))
        first.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        first.queryText = "Edited"
        first.search() // no language pick by the viewer
        // Silo's preferred subtitle language is now another language when the
        // dialog is reopened: the default follows it, not the remembered one.
        let reopened = SubtitleBrowseModel(
            identity: identity, actor: actor, model: nil, memory: memory, memoryScope: scope,
            defaultLanguage: SubtitleBrowseModel.LanguageFilter(tag: "de"))
        #expect(reopened.queryText == "Edited")
        #expect(reopened.language == SubtitleBrowseModel.LanguageFilter(tag: "de"))
    }

    @Test
    func aDifferentMediaStartsFromItsOwnTitle() {
        let memory = SubtitleBrowseMemory()
        let actor = FakeBrowseActor()
        let first = SubtitleBrowseModel(identity: identity, actor: actor, model: nil, memory: memory, memoryScope: scope)
        first.queryText = "Edited"
        first.search()
        let other = SubtitleMediaIdentity(mediaFileID: "99", title: "Other Film", year: 2020,
                                          seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let otherModel = SubtitleBrowseModel(identity: other, actor: actor, model: nil, memory: memory, memoryScope: scope)
        #expect(otherModel.queryText == "Other Film")
        #expect(otherModel.language == SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: nil))
    }

    @Test
    func aStaleTokenDiscardsTheSearchAnswer() async {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [SubtitleSearchResult(id: "a", provider: "p")])
        actor.searchDelay = .milliseconds(80)
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: nil)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        // Before the answer lands the session's live token moves on (a new
        // playback session or media file): the answer must not appear.
        actor.searchToken = SubtitleOperationToken(mediaFileID: "42", sessionID: "session-2",
                                                   playbackAttemptID: "attempt-2")
        try? await Task.sleep(for: .milliseconds(150))
        #expect(browser.results.isEmpty)
        #expect(browser.phase == .idle || browser.phase == .searching)
    }

    @Test
    func subtitleDelayIsAppliedToTheOverlayCueLookup() async throws {
        let transport = ScriptedSubtitleTransport()
        let engine = ScriptedSubtitleEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let baseURL = URL(string: "https://silo.example.com")!
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Interstellar", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: SubtitleBrowseSessionTests.capabilities,
            playbackContext: SubtitleBrowseSessionTests.context,
            clientFeatures: [], serverFeatures: [])
        let plan = SubtitleBrowseSessionTests.plan(fileID: 42, position: 0, inventory: [
            SubtitleTrack(trackID: "file:42:subtitle:0", combinedIndex: 0, source: .downloaded, codec: "subrip",
                          language: "en", label: "English", isForced: false, isDefault: false, isHearingImpaired: false,
                          delivery: .sidecar, url: "/api/v2/stream/session-1/subtitles/0?file_id=42",
                          fontBundleURL: nil, streamIndex: nil, containerTrackID: nil, isNativelySelectable: false,
                          hlsRendition: nil, isUnplayable: false, storedSubtitleID: "7")
        ])
        coordinator.beginNewAttempt(attemptID: "attempt-1")
        coordinator.adoptReplan(plan)
        model.update(plan: plan)
        session.subtitleTimeline = SubtitleTimeline(cues: [
            SubtitleCue(start: 10, end: 12, lines: ["Hello"], anchor: .bottom)
        ])
        session.overlaySubtitleActive = true
        model.update(isOverlaySubtitleActive: true)
        session.setSubtitleDelay(2)
        #expect(session.subtitleDelaySeconds == 2)
        #expect(model.subtitleDelaySeconds == 2)
        #expect(model.isSubtitleDelaySupported)
        // At source 11 the cue is not shown with +2 s delay (it shows at 12).
        session.updateSubtitleCue(at: 11)
        #expect(model.subtitleCueText == nil)
        session.updateSubtitleCue(at: 12)
        #expect(model.subtitleCueText == "Hello")
        // Negative delay shows the cue earlier.
        session.setSubtitleDelay(-2)
        session.updateSubtitleCue(at: 8)
        #expect(model.subtitleCueText == "Hello")
        // Reset restores the original timing, without touching the cues.
        session.setSubtitleDelay(0)
        session.updateSubtitleCue(at: 11)
        #expect(model.subtitleCueText == "Hello")
        // The temporary stepper adds to the profile offset; resetting the
        // stepper leaves the device's earlier timing intact.
        session.subtitleSyncSeconds = -1.25
        session.setSubtitleDelay(0.5)
        session.updateSubtitleCue(at: 9)
        #expect(model.subtitleCueText == nil)
        session.setSubtitleDelay(0)
        session.updateSubtitleCue(at: 9)
        #expect(model.subtitleCueText == "Hello")
    }
}

// MARK: - Track lookup

@MainActor
struct SubtitleTrackLookupTests {
    @Test
    func nextDownloadedOrdinalFollowsTheInventoryEnd() {
        let inventory = [
            SubtitleTrack(
                trackID: "file:42:subtitle:0", combinedIndex: 0, source: .external, codec: nil,
                language: "en", label: nil, isForced: false, isDefault: false, isHearingImpaired: false,
                delivery: .sidecar, url: nil, fontBundleURL: nil, streamIndex: nil,
                containerTrackID: nil, isNativelySelectable: false, hlsRendition: nil, isUnplayable: false),
            SubtitleTrack(
                trackID: "file:42:subtitle:1", combinedIndex: 1, source: .embedded, codec: nil,
                language: "en", label: nil, isForced: false, isDefault: false, isHearingImpaired: false,
                delivery: .other, url: nil, fontBundleURL: nil, streamIndex: 3,
                containerTrackID: nil, isNativelySelectable: false, hlsRendition: nil, isUnplayable: true)
        ]
        #expect(PlayerSession.nextDownloadedOrdinal(in: inventory) == 2)
        #expect(PlayerSession.nextDownloadedOrdinal(in: []) == 0)
    }

    @Test
    func storedTrackIsLocatedByItsID() {
        let track = SubtitleTrack(
            trackID: "file:42:subtitle:1", combinedIndex: 1, source: .downloaded, codec: nil,
            language: "en", label: nil, isForced: false, isDefault: false, isHearingImpaired: false,
            delivery: .sidecar, url: "/x?downloaded_subtitle_id=777", fontBundleURL: nil,
            streamIndex: nil, containerTrackID: nil, isNativelySelectable: false,
            hlsRendition: nil, isUnplayable: false, storedSubtitleID: "777")
        #expect(PlayerSession.activateableTrack(for: "777", in: [track]) == track)
        #expect(PlayerSession.activateableTrack(for: "888", in: [track]) == nil)
    }
}
