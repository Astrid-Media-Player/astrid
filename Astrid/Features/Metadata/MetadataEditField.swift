//
//  MetadataEditField.swift
//  Astrid
//
//  Which fields the metadata editor offers for each kind of title, and the
//  lock that keeps an edited field through a refresh.
//

import Foundation

/// A field the editor can change. The raw value names it on the bridge.
nonisolated enum MetadataEditField: String, CaseIterable, Sendable {
    case title, sortTitle, originalTitle, overview, tagline
    case year, releaseDate, firstAirDate, lastAirDate, airDate, airTime, airTimezone
    case runtime, contentRating, genres, studios, networks, countries
    case ratingImdb, ratingTmdb, ratingRTCritic, ratingRTAudience
    case imdbID, tmdbID, tvdbID, seasonNumber, episodeNumber

    /// The fields Silo stores for a kind (`docs/admin-catalog-api.md`, "Item
    /// metadata edits and refresh"). It answers an edit of any other field with
    /// success and drops the value, so those must not be offered.
    static func stored(forKind kind: String) -> [MetadataEditField] {
        switch kind {
        case "season":
            [.title, .originalTitle, .overview, .tagline, .airDate, .seasonNumber, .imdbID, .tmdbID, .tvdbID]
        case "episode":
            [
                .title, .sortTitle, .originalTitle, .overview, .tagline, .airDate, .runtime,
                .seasonNumber, .episodeNumber, .ratingImdb, .ratingTmdb, .imdbID, .tmdbID, .tvdbID
            ]
        case "series":
            allCases.filter { ![.releaseDate, .airDate, .seasonNumber, .episodeNumber].contains($0) }
        default:
            allCases.filter {
                ![.firstAirDate, .lastAirDate, .airDate, .airTime, .airTimezone, .seasonNumber, .episodeNumber]
                    .contains($0)
            }
        }
    }

    /// The `MetadataField` number that keeps this field's value when the title
    /// is refreshed or scanned. Several fields share a lock. Nil when the
    /// field has none. Silo finds rows by their numbers and IDs, never refreshes
    /// a season's or episode's other text, and cannot lock an episode's
    /// ratings.
    func lock(forKind kind: String) -> Int? {
        kind == "season" || kind == "episode" ? Self.childLocks[self] : Self.itemLocks[self]
    }

    private static let itemLocks: [MetadataEditField: Int] = [
        .title: 0, .sortTitle: 0, .originalTitle: 0, .overview: 1, .tagline: 1, .genres: 2,
        .studios: 3, .networks: 3, .ratingImdb: 6, .ratingTmdb: 6, .ratingRTCritic: 6,
        .ratingRTAudience: 6, .runtime: 7, .countries: 8, .contentRating: 9, .airTime: 11,
        .airTimezone: 11, .year: 13, .releaseDate: 13, .firstAirDate: 13, .lastAirDate: 13
    ]
    private static let childLocks: [MetadataEditField: Int] = [.title: 0, .overview: 1, .runtime: 7, .airDate: 13]

    /// The draft member holding this field's text.
    var draftPath: KeyPath<MetadataEditDraft, String> {
        switch self {
        case .title: \.title
        case .sortTitle: \.sortTitle
        case .originalTitle: \.originalTitle
        case .overview: \.overview
        case .tagline: \.tagline
        case .year: \.year
        case .releaseDate: \.releaseDate
        case .firstAirDate: \.firstAirDate
        case .lastAirDate: \.lastAirDate
        case .airDate: \.airDate
        case .airTime: \.airTime
        case .airTimezone: \.airTimezone
        case .runtime: \.runtime
        case .contentRating: \.contentRating
        case .genres: \.genres
        case .studios: \.studios
        case .networks: \.networks
        case .countries: \.countries
        case .ratingImdb: \.ratingImdb
        case .ratingTmdb: \.ratingTmdb
        case .ratingRTCritic: \.ratingRTCritic
        case .ratingRTAudience: \.ratingRTAudience
        case .imdbID: \.imdbID
        case .tmdbID: \.tmdbID
        case .tvdbID: \.tvdbID
        case .seasonNumber: \.seasonNumber
        case .episodeNumber: \.episodeNumber
        }
    }
}

/// Locks the viewer set or cleared by hand in the editor.
nonisolated struct MetadataLockChanges: Equatable, Sendable {
    var lock: Set<Int> = []
    var unlock: Set<Int> = []
}

/// Why a draft cannot be saved as typed.
nonisolated enum MetadataEditProblem: Error, Equatable, Sendable {
    case missingTitle
    case missingNumber
    case notANumber(String)

    var message: String {
        switch self {
        case .missingTitle:
            L10n.string("Enter a title.")
        case .missingNumber:
            L10n.string("Enter a season and episode number.")
        case .notANumber(let text):
            String(format: L10n.string("“%@” isn't a number. Nothing was saved."), text)
        }
    }
}
