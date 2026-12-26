//
//  MetadataEditBuilderTests.swift
//  AstridTests
//
//  What an edit sends to Silo, and the locks that make it last. The rules are
//  those of `docs/admin-catalog-api.md`, checked against a server at 189807c.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Metadata edit body builder")
struct MetadataEditBuilderTests {
    private let original = MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995)

    private func body(
        _ original: MetadataAdminDetail, locks: MetadataLockChanges = .init(),
        _ edit: (inout MetadataEditDraft) -> Void
    ) throws -> MetadataEditBody {
        var draft = MetadataEditDraft(detail: original)
        edit(&draft)
        return try MetadataEditBuilder.body(draft: draft, original: original, locks: locks)
    }

    /// The body as Silo receives it.
    private func json(_ body: MetadataEditBody) throws -> [String: WebJSON] {
        try #require(JSONDecoder().decode(WebJSON.self, from: JSONEncoder().encode(body)).objectValue)
    }

    @Test
    func unchangedDraftSendsNothing() throws {
        #expect(try body(original) { _ in }.isEmpty)
    }

    /// TMDB rates to three decimals and the editor shows one. Names can hold
    /// the comma that separates them. Neither is an edit.
    @Test
    func valuesThatDoNotSurviveBeingShownAreNotEdits() throws {
        let title = MetadataAdminDetail(
            testKind: "movie", title: "Heat", year: 1995,
            studios: ["Skydance Media, LLC", "Regency"], ratingTmdb: 7.952)
        #expect(try body(title) { _ in }.isEmpty)

        let edited = try json(body(title) { $0.studios += ", A24" })
        #expect(edited["studios"] == .array([.string("Skydance Media, LLC"), .string("Regency"), .string("A24")]))
        #expect(edited["rating_tmdb"] == nil)
    }

    @Test
    func changedFieldsAreSentWithTheLocksThatKeepThem() throws {
        let sent = try json(body(original) {
            $0.title = "Heat (Director's Cut)"
            $0.genres = "Crime, Thriller"
            $0.imdbID = "tt0113277"
        })
        #expect(Set(sent.keys) == ["title", "genres", "imdb_id", "locked_fields"])
        #expect(sent["genres"] == .array([.string("Crime"), .string("Thriller")]))
        // Provider IDs have no lock.
        #expect(sent["locked_fields"] == .array([.number(0), .number(2)]))
    }

    /// Silo clears dates, times and ratings on `null` and ignores it on every
    /// other field, which an empty value clears.
    @Test
    func clearingSendsWhatSiloClearsOn() throws {
        let full = MetadataAdminDetail(
            testKind: "movie", title: "Heat", year: 1995, overview: "Text", tagline: "Tag",
            releaseDate: "1995-12-15", runtime: 170, contentRating: "R", genres: ["Crime"],
            ratingTmdb: 7.9, imdbID: "tt0113277")
        let sent = try json(body(full) {
            $0.overview = " "
            $0.tagline = ""
            $0.contentRating = ""
            $0.year = ""
            $0.runtime = ""
            $0.genres = ""
            $0.imdbID = ""
            $0.releaseDate = ""
            $0.ratingTmdb = ""
        })
        for key in ["overview", "tagline", "content_rating", "imdb_id"] { #expect(sent[key] == .string(""), "\(key)") }
        for key in ["year", "runtime"] { #expect(sent[key] == .number(0), "\(key)") }
        #expect(sent["genres"] == .array([]))
        for key in ["release_date", "rating_tmdb"] { #expect(sent[key] == .null, "\(key)") }
    }

    @Test
    func locksSetByHandWinOverTheOnesAnEditAdds() throws {
        let locked = MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995, lockedFields: [2, 14])
        let sent = try json(body(locked, locks: .init(lock: [7], unlock: [0, 2])) { $0.title = "Heat!" })
        // The poster's lock is not the editor's to drop.
        #expect(sent["locked_fields"] == .array([.number(7), .number(14)]))
        // Nothing to say when the edit's lock is already there.
        let again = MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995, lockedFields: [0])
        #expect(try json(body(again) { $0.title = "Heat!" })["locked_fields"] == nil)
    }

    @Test
    func aDraftThatCannotBeReadIsRefusedInsteadOfSkipped() {
        #expect(throws: MetadataEditProblem.notANumber("soon")) { try body(original) { $0.year = "soon" } }
        #expect(throws: MetadataEditProblem.notANumber("good")) { try body(original) { $0.ratingImdb = "good" } }
        #expect(throws: MetadataEditProblem.missingTitle) { try body(original) { $0.title = " " } }
        let episode = MetadataAdminDetail(testKind: "episode", title: "Pilot", year: nil, seasonNumber: 1, episodeNumber: 2)
        #expect(throws: MetadataEditProblem.missingNumber) { try body(episode) { $0.episodeNumber = "" } }
    }

    /// Silo answers 200 to an edit of a field it has no column for.
    @Test
    func seasonsAndEpisodesOfferOnlyWhatSiloStores() throws {
        let season = MetadataAdminDetail(testKind: "season", title: "Season 1", year: nil, seasonNumber: 1)
        #expect(try body(season) {
            $0.sortTitle = "Order"
            $0.genres = "Drama"
            $0.runtime = "50"
            $0.contentRating = "TV-14"
        }.isEmpty)
        let sent = try json(body(season) {
            $0.overview = "Text"
            $0.tagline = "Tag"
            $0.airDate = "2022-02-18"
        })
        #expect(sent["locked_fields"] == .array([.number(1), .number(13)]))
        #expect(MetadataEditField.runtime.lock(forKind: "episode") == 7)
        #expect(MetadataEditField.tagline.lock(forKind: "season") == nil)
        #expect(!MetadataEditField.stored(forKind: "movie").contains(.seasonNumber))
        #expect(MetadataEditField.stored(forKind: "series").contains(.airTime))
    }
}
