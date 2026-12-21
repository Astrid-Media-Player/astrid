//
//  LibraryTerminologyTests.swift
//  Astrid
//
//  Section terminology follows the profile's library names: the server's
//  keyed built-in titles ("Recently Added Movies", "Recently Added TV") are
//  re-worded with the library name of that type ("Recently Added Films",
//  "Recently Added TV Shows"), while typed titles, generated library rows and
//  quirky or missing libraries fall back to the server's title.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Library terminology")
struct LibraryTerminologyTests {
    private func library(_ id: String, _ name: String, _ kind: Library.Kind) -> Library {
        Library(id: id, name: name, kind: kind)
    }

    @Test
    func builtInRowsFollowTheLibraryNames() {
        let terminology = LibraryTerminology(libraries: [
            library("1", "Films", .movies),
            library("2", "TV Shows", .tvShows)
        ])
        let movies = terminology.displayTitle(
            title: "Recently Added Movies",
            titleKey: "home.section.recentlyAddedMovies",
            titleArgs: nil
        )
        #expect(movies == "Recently Added Films")
        let shows = terminology.displayTitle(
            title: "Recently Added TV",
            titleKey: "home.section.recentlyAddedTv",
            titleArgs: nil
        )
        #expect(shows == "Recently Added TV Shows")
        #expect(
            terminology.displayTitle(
                title: "Top Rated TV", titleKey: "home.section.topRatedTv", titleArgs: nil
            ) == "Top Rated TV Shows"
        )
        #expect(
            terminology.displayTitle(
                title: "Recently Released Movies", titleKey: "home.section.recentlyReleasedMovies", titleArgs: nil
            ) == "Recently Released Films"
        )
        #expect(
            terminology.displayTitle(
                title: "Returning Shows", titleKey: "home.section.returningShows", titleArgs: nil
            ) == "Returning TV Shows"
        )
    }

    @Test
    func missingLibrariesKeepTheStandardWording() {
        let terminology = LibraryTerminology(libraries: [])
        #expect(
            terminology.displayTitle(
                title: "Recently Added Movies",
                titleKey: "home.section.recentlyAddedMovies",
                titleArgs: nil
            ) == "Recently Added Movies"
        )
        #expect(
            terminology.displayTitle(
                title: "Recently Added TV", titleKey: "home.section.recentlyAddedTv", titleArgs: nil
            ) == "Recently Added TV"
        )
    }

    @Test
    func aBlankLibraryNameFallsBackToTheStandardWording() {
        let terminology = LibraryTerminology(libraries: [library("1", "   ", .movies)])
        #expect(terminology.movies == nil)
        #expect(
            terminology.displayTitle(
                title: "Recently Added Movies",
                titleKey: "home.section.recentlyAddedMovies",
                titleArgs: nil
            ) == "Recently Added Movies"
        )
    }

    @Test
    func onlyOneKindOfLibraryRenamesItsOwnRows() {
        let terminology = LibraryTerminology(libraries: [library("1", "Films", .movies)])
        #expect(
            terminology.displayTitle(
                title: "Recently Added Movies",
                titleKey: "home.section.recentlyAddedMovies",
                titleArgs: nil
            ) == "Recently Added Films"
        )
        #expect(
            terminology.displayTitle(
                title: "Recently Added TV", titleKey: "home.section.recentlyAddedTv", titleArgs: nil
            ) == "Recently Added TV"
        )
    }

    @Test
    func typedTitlesAreNeverReworded() {
        let terminology = LibraryTerminology(libraries: [library("1", "Films", .movies)])
        // An administrator's or profile's own title carries no key.
        #expect(
            terminology.displayTitle(title: "Recently Added Movies", titleKey: nil, titleArgs: nil)
                == "Recently Added Movies"
        )
        // An unknown key keeps the server's title.
        #expect(
            terminology.displayTitle(
                title: "Continue Watching", titleKey: "home.section.continueWatching", titleArgs: nil
            ) == "Continue Watching"
        )
    }

    @Test
    func generatedLibraryRowsKeepTheirLibraryArgument() {
        let terminology = LibraryTerminology(libraries: [library("1", "Films", .movies)])
        #expect(
            terminology.displayTitle(
                title: "Recently Added in Audiobooks",
                titleKey: "home.section.recentlyAddedIn",
                titleArgs: ["library": "Audiobooks"]
            ) == "Recently Added in Audiobooks"
        )
        // A missing argument leaves the server's title untouched.
        #expect(
            terminology.displayTitle(
                title: "Recently Added in Audiobooks",
                titleKey: "home.section.recentlyAddedIn",
                titleArgs: nil
            ) == "Recently Added in Audiobooks"
        )
    }

    @Test
    func quirkyLibraryNamesAreInsertedAsSent() {
        let terminology = LibraryTerminology(libraries: [library("1", "Films 4K", .movies)])
        #expect(
            terminology.displayTitle(
                title: "Recently Added Movies",
                titleKey: "home.section.recentlyAddedMovies",
                titleArgs: nil
            ) == "Recently Added Films 4K"
        )
    }

    @Test
    func bookLibraryNamesFollowTheirTypes() {
        let terminology = LibraryTerminology(libraries: [
            library("3", "Audiobooks", .other("audiobooks")),
            library("4", "My Books", .other("ebooks")),
            library("5", "Manga Shelf", .other("manga"))
        ])
        #expect(
            terminology.displayTitle(
                title: "Recently Added Ebooks",
                titleKey: "home.section.recentlyAddedEbooks",
                titleArgs: nil
            ) == "Recently Added My Books"
        )
        #expect(
            terminology.displayTitle(
                title: "Recently Added Manga",
                titleKey: "home.section.recentlyAddedManga",
                titleArgs: nil
            ) == "Recently Added Manga Shelf"
        )
        #expect(
            terminology.displayTitle(
                title: "Recently Added Audiobooks",
                titleKey: "home.section.recentlyAddedAudiobooks",
                titleArgs: nil
            ) == "Recently Added Audiobooks"
        )
    }
}

@Suite("Section title decoding")
struct HomeSectionTitleKeyTests {
    @Test
    func aSectionDecodesTheServersTitleKeyAndArgs() throws {
        let data = Data(#"""
        {"id": "s1", "section_type": "recently_added", "title": "Recently Added in Films",
         "title_key": "home.section.recentlyAddedIn", "title_args": {"library": "Films"},
         "items": [], "collections": [], "has_more": false}
        """#.utf8)
        let section = try JSONDecoder().decode(HomeSection.self, from: data)
        #expect(section.titleKey == "home.section.recentlyAddedIn")
        #expect(section.titleArgs == ["library": "Films"])
        // Generated rows already carry the library name.
        #expect(section.title == "Recently Added in Films")
    }

    @Test
    func aTypedTitleHasNoKey() throws {
        let data = Data(#"""
        {"id": "s2", "section_type": "recently_added", "title": "Our Picks",
         "items": [], "collections": [], "has_more": false}
        """#.utf8)
        let section = try JSONDecoder().decode(HomeSection.self, from: data)
        #expect(section.titleKey == nil)
        #expect(section.titleArgs == nil)
    }

    @Test
    func aRowReWordedForTheLibrariesKeepsItsServerTitleKey() throws {
        let data = Data(#"""
        {"id": "s3", "section_type": "recently_added", "title": "Recently Added Movies",
         "title_key": "home.section.recentlyAddedMovies",
         "items": [], "collections": [], "has_more": false}
        """#.utf8)
        let section = try JSONDecoder().decode(HomeSection.self, from: data)
        let terminology = LibraryTerminology(movies: "Films")
        let display = section.withDisplayTitle(terminology)
        #expect(display.title == "Recently Added Films")
        #expect(display.titleKey == "home.section.recentlyAddedMovies")
    }
}
