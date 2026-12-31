//
//  SubtitleBrowseDialogTests.swift
//  AstridTests
//
//  The "Browse Subtitles…" dialog model: language defaults, search, selection
//  and outcome handling.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct SubtitleLanguageOptionsTests {
    @Test func languageFilteringKeepsSelectionWhenVisibleAndHandlesNoMatches() {
        let selected = SubtitleBrowseModel.LanguageFilter(tag: "pt-BR")
        let options = SubtitleLanguageOptions(selection: selected, query: " PORT ")
        #expect(options.matches.contains(selected))
        #expect(options.highlighted == selected)
        #expect(SubtitleLanguageOptions(selection: selected, query: "pt-pt").highlighted?.tag == "pt-PT")
        var empty = SubtitleLanguageOptions(selection: selected, query: "no-such-language")
        empty.move(by: 1)
        #expect(empty.highlighted == nil)
        #expect(SubtitleLanguageOptions(selection: selected).highlighted == selected)
    }

    @Test func keyboardNavigationStopsAtBothEnds() throws {
        var options = SubtitleLanguageOptions(selection: .init(tag: "en"))
        let first = try #require(options.matches.first)
        options.highlighted = first
        options.move(by: -1)
        #expect(options.highlighted == first)
        options.move(by: 1)
        #expect(options.highlighted == options.matches.dropFirst().first)
        options.highlighted = options.matches.last
        options.move(by: 1)
        #expect(options.highlighted == options.matches.last)
    }
}

// MARK: - Dialog model

@MainActor
struct SubtitleBrowseModelTests {
    private let identity = SubtitleMediaIdentity(
        mediaFileID: "42", title: "Interstellar", year: 2014,
        seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)

    private func makeModel(actor: FakeBrowseActor, model: PlayerModel? = nil) -> SubtitleBrowseModel {
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: model)
        return browser
    }

    @Test
    func openingPrefillsTheTitleAndDoesNotSearch() async {
        let actor = FakeBrowseActor()
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(browser.queryText == "Interstellar")
        #expect(browser.phase == .idle)
        #expect(actor.searchCalls.isEmpty)
        #expect(browser.providerState == .available)
        #expect(browser.canSearch)
    }

    @Test
    func theSearchFieldPrefillsTheFilenameWhenTheServerExposesIt() async {
        let identity = SubtitleMediaIdentity(
            mediaFileID: "42", title: "Interstellar", year: 2014, seriesTitle: nil,
            seasonNumber: nil, episodeNumber: nil,
            filePath: "/Movies/Interstellar (2014)/Interstellar.2014.1080p.BluRay.mkv")
        let actor = FakeBrowseActor()
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: nil)
        // The filename alone — never the directory path.
        #expect(browser.queryText == "Interstellar.2014.1080p.BluRay.mkv")
        #expect(browser.identity.displayLine == "Interstellar · 2014")
        let plain = SubtitleMediaIdentity(
            mediaFileID: "43", title: "Oblivion", year: 2014, seriesTitle: nil,
            seasonNumber: nil, episodeNumber: nil, filePath: "/mnt/files/shows/Oblivion-2014.mp4")
        #expect(plain.searchQuery == "Oblivion-2014.mp4")
    }

    @Test
    func anEpisodeDisplayLineIsShowNameHyphenatedWithNumbering() throws {
        let identity = SubtitleMediaIdentity(
            mediaFileID: "42", title: "Breaking Bad", year: nil, seriesTitle: "Breaking Bad",
            seasonNumber: 2, episodeNumber: 5)
        #expect(identity.displayLine == "Breaking Bad · S2E5")
        #expect(identity.isEpisode)
        let watchIdentity = SubtitleMediaIdentity.from(
            watch: try WatchState(data: Data("""
            {"content_id":"episode:show-s02e05","title":"Episode Five","series_title":"Breaking Bad",
             "series_id":"series-1","season_number":2,"episode_number":5,"versions":[]}
            """.utf8)),
            mediaFileID: "42",
            fallbackPath: "/TV/Breaking Bad/Season 02/Breaking.Bad.S02E05.720p.mkv")
        #expect(watchIdentity.title == "Breaking Bad")
        #expect(watchIdentity.displayLine == "Breaking Bad · S2E5")
        #expect(watchIdentity.searchQuery == "Breaking.Bad.S02E05.720p.mkv")
    }

    @Test
    func theLanguageStartsOnTheProfilesPreferredSubtitleLanguage() {
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: "fr")
            == SubtitleBrowseModel.LanguageFilter(tag: "fr"))
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: "pt_br")
            == SubtitleBrowseModel.LanguageFilter(tag: "pt-BR"))
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: "nb")
            == SubtitleBrowseModel.LanguageFilter(tag: "no"))
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: "xx")
            == SubtitleBrowseModel.LanguageFilter(tag: "en"))
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: nil)
            == SubtitleBrowseModel.LanguageFilter(tag: "en"))
        // English variants — American or British — open on English.
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: "en-US")
            == SubtitleBrowseModel.LanguageFilter(tag: "en"))
        #expect(SubtitleBrowseModel.LanguageFilter.preferredDefault(profilePreference: "en-GB")
            == SubtitleBrowseModel.LanguageFilter(tag: "en"))
        // No "all languages" option: every choice is a single language tag.
        #expect(SubtitleBrowseModel.LanguageFilter.choices.count == SubtitleBrowseModel.LanguageFilter.codes.count)
        #expect(!SubtitleBrowseModel.LanguageFilter.choices.contains { $0.tag.isEmpty })
    }

    @Test
    func aSearchAlwaysSendsExactlyOneChosenLanguage() async {
        let actor = FakeBrowseActor()
        let browser = SubtitleBrowseModel(
            identity: identity, actor: actor, model: nil,
            defaultLanguage: SubtitleBrowseModel.LanguageFilter(tag: "de"))
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(browser.language == SubtitleBrowseModel.LanguageFilter(tag: "de"))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(actor.searchCalls.first?.languages == ["de"])
        #expect(browser.phase == .empty)
        #expect(browser.emptyMessage.contains("German"))
    }

    @Test
    func theQueryIsEditableAndSearchUsesTheChosenLanguage() async {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [
            SubtitleSearchResult(id: "a", provider: "subdl", language: "en"),
            SubtitleSearchResult(id: "b", provider: "subdl", language: "en")
        ])
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.queryText = "Interstellar 4K"
        browser.setLanguage(SubtitleBrowseModel.LanguageFilter(tag: "ar"))
        #expect(browser.phase == .idle)
        browser.search()
        #expect(browser.phase == .searching)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(actor.searchCalls.count == 1)
        #expect(actor.searchCalls.first?.languages == ["ar"])
        #expect(actor.searchCalls.first?.mediaFileID == "42")
        #expect(browser.phase == .results)
        #expect(browser.results.count == 2)
        #expect(browser.visibleRows.count == 2)
    }

    @Test
    func anEmptySearchShowsTheEmptyState() async {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [])
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(browser.phase == .empty)
        #expect(browser.emptyMessage.contains("Interstellar"))
    }

    @Test
    func aFailedSearchShowsTheErrorAndCanRetry() async {
        let actor = FakeBrowseActor()
        actor.searchError = SiloAPIError.problem(
            SiloProblem(type: "https://silo/api/v2/problems/dependency_unavailable", title: "Unavailable",
                        status: 503, detail: "Subtitle providers are unavailable.", instance: "/api/v2/subtitles/search"))
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        guard case .failed(let message) = browser.phase else {
            Issue.record("expected a failure, got \(browser.phase)")
            return
        }
        #expect(message.contains("unavailable"))
        actor.searchError = nil
        actor.searchResponse = SubtitleSearchResponse(results: [SubtitleSearchResult(id: "a")])
        browser.retrySearch()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(browser.phase == .results)
        #expect(actor.searchCalls.count == 2)
    }

    @Test
    func largeResultSetsRevealIncrementally() async {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: (0..<120).map { SubtitleSearchResult(id: "r\($0)") })
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(browser.visibleRows.count == SubtitleBrowseModel.pageSize)
        #expect(browser.hasMoreRows)
        browser.loadMoreIfNeeded(after: browser.visibleRows.count - 3)
        #expect(browser.visibleRows.count == SubtitleBrowseModel.pageSize * 2)
    }

    @Test
    func selectingDownloadsShowsSpinnerClosesOnActivationAndToasts() async throws {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [
            SubtitleSearchResult(id: "a", provider: "subdl", language: "en", releaseName: "Film.Release")
        ])
        actor.addOutcome = .activated(language: "en")
        let model = PlayerModel(title: "Interstellar", subtitle: nil, itemID: "movie:1")
        let browser = makeModel(actor: actor, model: model)
        model.attachSubtitleBrowser(browser)
        model.openMenu = .browseSubtitles
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        let row = try #require(browser.visibleRows.first)

        actor.addDelay = .milliseconds(120)
        browser.select(row)
        // Immediately: the row shows a spinner, other rows are disabled.
        #expect(browser.retrievingKey == row.id)
        if case .retrieving = browser.state(for: row) {} else { Issue.record("expected retrieving state") }
        #expect(browser.isRowDisabled(row))
        // A second selection while retrieving is ignored.
        browser.select(row)
        #expect(browser.retrievingKey == row.id)

        try? await Task.sleep(for: .milliseconds(220))
        #expect(actor.addCalls.count == 1)
        #expect(browser.retrievingKey == nil)
        // Closed only after activation, and confirmed through the notice bar.
        #expect(model.openMenu == nil)
        #expect(model.subtitleBrowser == nil)
        #expect(model.notice?.message == "English subtitles have been added.")
        #expect(model.notice?.kind == .success)
    }

    @Test
    func aFailedActivationKeepsTheDialogOpenAndAllowsAnotherSelection() async throws {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [
            SubtitleSearchResult(id: "a", provider: "subdl", language: "en"),
            SubtitleSearchResult(id: "b", provider: "subdl", language: "fr")
        ])
        actor.addOutcome = .activationFailed("The player couldn't turn on that subtitle.")
        let model = PlayerModel(title: "Interstellar", subtitle: nil, itemID: "movie:1")
        let browser = makeModel(actor: actor, model: model)
        model.attachSubtitleBrowser(browser)
        model.openMenu = .browseSubtitles
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        let first = try #require(browser.visibleRows.first)
        let second = try #require(browser.visibleRows.last)

        browser.select(first)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(browser.retrievingKey == nil)
        if case .activationFailed = browser.state(for: first) {} else { Issue.record("expected activation failure") }
        #expect(model.openMenu == .browseSubtitles)
        #expect(model.notice == nil)

        #expect(browser.selectionError == "The player couldn't turn on that subtitle.")
        #expect(browser.isRowDisabled(first))
        browser.select(first)
        #expect(!browser.isRetrieving)

        // Another result can still be selected.
        actor.addOutcome = .activated(language: "fr")
        browser.select(second)
        try? await Task.sleep(for: .milliseconds(120))
        #expect(actor.addCalls.count == 2)
        #expect(model.openMenu == nil)
        #expect(model.notice?.message == "French subtitles have been added.")
    }

    @Test
    func aFailedDownloadKeepsTheDialogOpenWithTheServersReason() async throws {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [SubtitleSearchResult(id: "a", language: "en")])
        actor.addOutcome = .failed("That subtitle is no longer available.")
        let model = PlayerModel(title: "Interstellar", subtitle: nil, itemID: "movie:1")
        let browser = makeModel(actor: actor, model: model)
        model.attachSubtitleBrowser(browser)
        model.openMenu = .browseSubtitles
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        let row = try #require(browser.visibleRows.first)
        browser.select(row)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(browser.selectionError == "That subtitle is no longer available.")
        #expect(model.openMenu == .browseSubtitles)
        // The same result can be tried again after a definite failure.
        #expect(!browser.isRowDisabled(row))
    }

    @Test
    func storedResultsCannotStartAnotherDownload() async throws {
        let actor = FakeBrowseActor()
        let result = SubtitleSearchResult(id: "a", provider: "example", language: "en")
        actor.searchResponse = SubtitleSearchResponse(results: [result])
        actor.searchResponse.storedKeys = [result.uniqueKey]
        let browser = makeModel(actor: actor)
        browser.prepare()
        await browser.statusTask?.value
        browser.search()
        await browser.searchTask?.value
        let row = try #require(browser.visibleRows.first)
        #expect(browser.state(for: row) == .stored)
        #expect(browser.isRowDisabled(row))
        browser.select(row)
        #expect(!browser.isRetrieving)
        #expect(actor.addCalls.isEmpty)
    }

    @Test
    func anUncertainOutcomeHoldsTheResult() async throws {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [SubtitleSearchResult(id: "a", language: "en")])
        actor.addOutcome = .unknownOutcome("Timed out.")
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        try? await Task.sleep(for: .milliseconds(60))
        let row = try #require(browser.visibleRows.first)
        browser.select(row)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(browser.selectionError?.contains("Timed out.") == true)
        if case .unconfirmed = browser.state(for: row) {} else { Issue.record("expected unconfirmed") }
        #expect(browser.isRowDisabled(row))
        browser.select(row)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(actor.addCalls.count == 1)
    }

    @Test
    func aStaleSearchAnswerIsNotShown() async {
        let actor = FakeBrowseActor()
        actor.searchResponse = SubtitleSearchResponse(results: [SubtitleSearchResult(id: "old")])
        actor.searchDelay = .milliseconds(150)
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        browser.search()
        // Before the first answer lands, a new search replaces it.
        actor.searchDelay = .milliseconds(10)
        actor.searchResponse = SubtitleSearchResponse(results: [SubtitleSearchResult(id: "new")])
        browser.search()
        try? await Task.sleep(for: .milliseconds(260))
        #expect(browser.results.map(\.id) == ["new"])
        #expect(browser.phase == .results)
    }

    @Test
    func unavailableProvidersExplainThemselves() async {
        let actor = FakeBrowseActor()
        actor.providerState = .notConfigured("No subtitle providers are connected to this server.")
        let browser = makeModel(actor: actor)
        browser.prepare()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(browser.providerState == .notConfigured("No subtitle providers are connected to this server."))
        #expect(!browser.canSearch)
    }
}
