//
//  ContinueWatchingTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// What a Continue Watching card leads with, and what an episode's page says
/// about the show it came from.
@MainActor
struct ContinueWatchingTests {
    private func episode(
        title: String = "Half Loop",
        seriesTitle: String? = "Severance",
        seriesID: String? = "series:severance",
        season: Int? = 1,
        episode: Int? = 2
    ) -> CatalogCard {
        CatalogCard(
            id: "episode:severance-s01e02", kind: "episode", title: title, seriesTitle: seriesTitle,
            seriesID: seriesID, year: nil, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: 300, durationSeconds: 3240, progressUpdatedAt: nil, itemSource: "in_progress",
            episodeNumber: episode, seasonNumber: season, userState: nil
        )
    }

    private func movie() -> CatalogCard {
        CatalogCard(
            id: "movie:heat-1995", kind: "movie", title: "Heat", seriesTitle: nil, seriesID: nil,
            year: 1995, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil
        )
    }

    // MARK: - The card

    /// The report: the episode name was the headline. The show leads, and the
    /// episode — numbered and named — sits underneath.
    @Test
    func anEpisodeCardLeadsWithTheShowAndNamesTheEpisodeBelow() {
        var card = episode()
        card.episodeGroupTitle = "Series 1"
        #expect(card.headline == "Severance")
        #expect(card.subtitle == "Series 1 Episode 2 · Half Loop")
        #expect(card.compactSubtitle == "S1 E2 · Half Loop")
        card.episodeGroupTitle = "The Final Season"
        #expect(card.subtitle == "The Final Season Episode 2 · Half Loop")
        #expect(card.compactSubtitle == "E2 · Half Loop")
    }

    /// With no series title the card cannot pretend to know the show, so it
    /// falls back to its own name, said once, with the number underneath.
    @Test(arguments: [nil, ""])
    func anEpisodeWithoutASeriesTitleFallsBackToItsOwnName(seriesTitle: String?) {
        let card = episode(seriesTitle: seriesTitle)
        #expect(card.headline == "Half Loop")
        #expect(card.subtitle == "Season 1 Episode 2")
        #expect(card.compactSubtitle == "S1 E2")
        #expect(episode(seriesTitle: seriesTitle, season: nil, episode: nil).subtitle == nil)
    }

    /// A film is unchanged: its own title leads, its year follows.
    @Test
    func aMovieCardLeadsWithItsOwnTitle() {
        let card = movie()
        #expect(card.headline == "Heat")
        #expect(card.subtitle == "1995")
        #expect(card.compactSubtitle == nil)
    }

    /// The report: one big clickable area hid that an episode card names two
    /// things. The show's name is its own target and the episode's line is
    /// another; a film has one target, because it has one title.
    @Test
    func anEpisodeCardHasTwoSeparateTargets() {
        let card = episode()
        #expect(card.headlineActionable, "the show's name opens the show")
        #expect(card.subtitleIsOwnTitle, "the episode's line opens the episode")
    }

    /// A film's title is a target too; what it does not have is a second one,
    /// because its year is not a destination.
    @Test
    func aMovieCardHasOneTarget() {
        let card = movie()
        #expect(card.headlineActionable, "the film's title opens the film")
        #expect(!card.subtitleIsOwnTitle, "its year is not a destination")
    }

    @Test
    func theBridgeKeepsTheShowAndEpisodeTargetsSeparate() {
        let card = WebFeatureMapper.card(episode())
        #expect(card.seriesID == "series:severance")
        #expect(card.id == "episode:severance-s01e02")
    }

    /// The report: only Continue Watching had a clickable title. A title is a
    /// title in every row, so the rule is not limited to episodes.
    @Test
    func everyCardHasAClickableTitle() {
        #expect(movie().headlineActionable, "a film's title opens the film")
        #expect(episode().headlineActionable, "an episode's headline opens the show")
    }

    /// The line under the headline is a separate target only where it names
    /// something other than the headline: an episode's own title. A film's
    /// year is not a destination.
    @Test
    func onlyAnEpisodesLineIsItsOwnTarget() {
        #expect(episode().subtitleIsOwnTitle)
        #expect(!movie().subtitleIsOwnTitle)
    }

    // MARK: - The episode page

    private var episodePage: TitleDetail {
        TitleDetail(
            id: "episode:severance-s01e02", kind: "episode", title: "Half Loop",
            overview: "", tagline: "", genres: [], backdropURL: nil, posterURL: nil,
            runtimeMinutes: 54, year: nil, contentRating: "TV-14", seasonCount: nil,
            episodeCount: nil, airDate: "", showStatus: "", seasonNumber: 1, episodeNumber: 2,
            seriesID: "series:severance", seriesTitle: "Severance", cast: []
        )
    }

    @Test
    func theEpisodePageKnowsTheShowItBelongsTo() {
        let page = episodePage
        #expect(page.isEpisode)
        #expect(page.hasParentSeries)
        #expect(page.seriesTitle == "Severance")
    }

    /// An episode of an unknown show offers no way back, rather than a link to
    /// nowhere.
    @Test
    func anEpisodeWithoutASeriesHasNoWayBack() {
        let orphan = TitleDetail(
            id: "episode:x", kind: "episode", title: "X", overview: "", tagline: "", genres: [],
            backdropURL: nil, posterURL: nil, runtimeMinutes: 40, year: nil, contentRating: "",
            seasonCount: nil, episodeCount: nil, airDate: "", showStatus: "", seasonNumber: nil, episodeNumber: nil,
            seriesID: nil, seriesTitle: "", cast: []
        )
        #expect(!orphan.hasParentSeries)
    }
}
