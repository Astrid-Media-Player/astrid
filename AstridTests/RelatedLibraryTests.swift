//
//  RelatedLibraryTests.swift
//  Astrid
//
//  A "See all" list keeps its related library highlighted in the sidebar: the
//  row's own `library_id`, else the library of the media family its title or
//  cards name ("Recently Added Movies" → the movies library). A mixed Home
//  row that names no single library stays unowned.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
@Suite("Sidebar library for See all")
struct RelatedLibraryTests {
    private func section(_ json: String) throws -> HomeSection {
        try JSONDecoder().decode(HomeSection.self, from: Data(json.utf8))
    }

    @Test
    func theRowDecodesItsLibraryIdAndMediaFamilyComesFromTheTitleKeyOrCards() throws {
        let movies = try section(#"""
        {"id": "recently_added_movies", "section_type": "recently_added", "title": "Recently Added Movies",
         "title_key": "home.section.recentlyAddedMovies", "library_id": "1",
         "items": [{"content_id": "movie:heat", "type": "movie", "title": "Heat"}]}
        """#)
        #expect(movies.libraryID == "1")
        #expect(WebFeatureMapper.mediaFamily(movies) == "movies")

        let shows = try section(#"""
        {"id": "recently_added_tv", "section_type": "recently_added", "title": "Recently Added TV",
         "title_key": "home.section.recentlyAddedTv",
         "items": [{"content_id": "series:lost", "type": "series", "title": "Lost"}]}
        """#)
        #expect(shows.libraryID == nil)
        #expect(WebFeatureMapper.mediaFamily(shows) == "tvShows")

        let mixed = try section(#"""
        {"id": "trending", "section_type": "recently_added", "title": "Trending",
         "items": [{"content_id": "movie:heat", "type": "movie", "title": "Heat"},
                   {"content_id": "series:lost", "type": "series", "title": "Lost"}]}
        """#)
        #expect(WebFeatureMapper.mediaFamily(mixed) == nil)
    }

    @Test
    func cardsAloneNameTheFamilyWhenTheRowHasNoTitleKey() throws {
        let filmsOnly = try section(#"""
        {"id": "custom", "section_type": "recently_added", "title": "Picks",
         "items": [{"content_id": "movie:heat", "type": "movie", "title": "Heat"},
                   {"content_id": "movie:up", "type": "movie", "title": "Up"}]}
        """#)
        #expect(WebFeatureMapper.mediaFamily(filmsOnly) == "movies")
        let episodesOnly = try section(#"""
        {"id": "custom", "section_type": "recently_added", "title": "Picks",
         "items": [{"content_id": "series:lost", "type": "series", "title": "Lost"},
                   {"content_id": "episode:1", "type": "episode", "title": "Pilot", "series_title": "Lost"}]}
        """#)
        #expect(WebFeatureMapper.mediaFamily(episodesOnly) == "tvShows")
    }
}

@MainActor
@Suite("Related library on the section state")
struct RelatedLibraryStateTests {
    private static let layout = Data(#"""
    {"sections": [{"id": "recently_added_movies", "section_type": "recently_added",
                   "title": "Recently Added Movies", "title_key": "home.section.recentlyAddedMovies"},
                  {"id": "trending", "section_type": "recently_added", "title": "Trending"},
                  {"id": "default-recommended-for-you", "section_type": "recommended_for_you",
                   "title": "Recommended for You", "title_key": "home.section.recommendedForYou"}],
     "included_sections": [{"id": "recently_added_movies", "section_type": "recently_added",
                            "title": "Recently Added Movies", "title_key": "home.section.recentlyAddedMovies",
                            "items": [{"content_id": "movie:heat", "type": "movie", "title": "Heat"}]},
                           {"id": "trending", "section_type": "recently_added", "title": "Trending",
                            "items": [{"content_id": "movie:heat", "type": "movie", "title": "Heat"},
                                      {"content_id": "series:lost", "type": "series", "title": "Lost"}]},
                           {"id": "default-recommended-for-you", "section_type": "recommended_for_you",
                            "title": "Recommended for You", "title_key": "home.section.recommendedForYou",
                            "items": [{"content_id": "movie:heat", "type": "movie", "title": "Heat"},
                                      {"content_id": "series:lost", "type": "series", "title": "Lost"}]}]}
    """#.utf8)

    private static let libraries = Data(#"""
    {"items": [{"id": "lib-movies", "name": "Films", "type": "movies"},
               {"id": "lib-tv", "name": "Shows", "type": "series"}]}
    """#.utf8)

    /// A Home reading whose rows are the fixed layout above.
    private final class LayoutStub: HomeReading, @unchecked Sendable {
        func layout(_ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?) async throws -> HomeLayout {
            try JSONDecoder().decode(HomeLayout.self, from: RelatedLibraryStateTests.layout)
        }
        func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
            try JSONDecoder().decode(HomeSection.self, from: RelatedLibraryStateTests.layout)
        }
        func libraries(_ scope: ProfileScope) async throws -> [Library] {
            try JSONDecoder().decode(LibraryList.self, from: RelatedLibraryStateTests.libraries).items
        }
        func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
        func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
        func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    }

    private func makeController() throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let profile = AccountProfile(
            id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        let base = URL(string: "http://10.0.0.2:8090")!
        controller.homeModel = HomeModel(
            client: LayoutStub(),
            baseURL: base,
            profile: profile,
            accountName: "laura",
            scope: { ProfileScope(baseURL: base, accessToken: "token", profileID: profile.id, profileToken: nil) },
            posterWidth: { nil }
        )
        return controller
    }

    @Test
    func aMoviesHomeRowResolvesToTheMoviesLibrary() async throws {
        let controller = try makeController()
        _ = try await controller.handleHomeLayout(nil)
        let listing = try JSONDecoder().decode(LibraryList.self, from: Self.libraries).items
        #expect(controller.relatedLibraryID(for: .home("recently_added_movies")) == listing[0].id)
    }

    @Test
    func aMixedHomeRowHasNoRelatedLibraryAndALibraryRowKeepsItsOwn() async throws {
        let controller = try makeController()
        _ = try await controller.handleHomeLayout(nil)
        #expect(controller.relatedLibraryID(for: .home("trending")) == nil)
        #expect(controller.relatedLibraryID(for: .library("recently_added", in: "lib-tv")) == "lib-tv")
    }

    @Test
    func aRecommendedForYouHomeRowHighlightsForYou() async throws {
        let controller = try makeController()
        let state = try await controller.handleHomeLayout(nil)
        #expect(controller.relatedLibraryID(for: .home("default-recommended-for-you")) == "forYou")
        let row = state.rows.first { $0.id == "default-recommended-for-you" }
        #expect(row?.relatedDestination == "forYou")
        #expect(row?.titleKey == "home.section.recommendedForYou")
        let moviesRow = state.rows.first { $0.id == "recently_added_movies" }
        #expect(moviesRow?.relatedDestination == "lib-movies")
    }

    @Test
    func aLibraryFilteredRecommendedRowKeepsItsLibrary() async throws {
        let controller = try makeController()
        _ = try await controller.handleHomeLayout(nil)
        let scoped = HomeSection(
            id: "default-recommended-for-you", sectionType: "recommended_for_you", title: "Recommended for You",
            titleKey: "home.section.recommendedForYou", isFeatured: false, isCustom: false, items: [], collections: [],
            hasMore: false, libraryID: "lib-tv"
        )
        let home = try #require(controller.homeModel)
        #expect(controller.relatedDestination(for: scoped, in: home) == "lib-tv")
    }

    @Test
    func theHomeSectionCarriesItsMediaFamily() async throws {
        let controller = try makeController()
        let state = try await controller.handleHomeLayout(nil)
        let movies = state.rows.first { $0.id == "recently_added_movies" }
        #expect(movies?.mediaFamily == "movies")
        let trending = state.rows.first { $0.id == "trending" }
        #expect(trending?.mediaFamily == nil)
        #expect(state.libraries.first { $0.id == "lib-tv" }?.kind == "tvShows")
    }
}
