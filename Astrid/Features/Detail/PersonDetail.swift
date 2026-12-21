//
//  PersonDetail.swift
//  Astrid
//

import Foundation

/// One credited person, from `getPerson`.
///
/// The contract returns a person only when the acting profile can see at least
/// one of their credits; otherwise it answers `404`, exactly as for an unknown
/// id, so a person who appears only in titles this profile cannot see is never
/// named. The page therefore treats "not found" as "not available here".
nonisolated struct PersonDetail: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let biography: String
    /// `YYYY-MM-DD`, as the contract sends dates.
    let birthDate: String
    let birthplace: String
    let deathDate: String
    /// Presigned, short-lived; absent when the person has no photo.
    let photoURL: URL?
    /// The person's own website, when they have one.
    let homepage: String
    /// External provider ids, for building outbound profile links.
    let imdbID: String
    let tmdbID: String
    let tvdbID: String
}

extension PersonDetail: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case biography = "bio"
        case birthDate = "birth_date"
        case birthplace
        case deathDate = "death_date"
        case homepage
        case photoURL = "photo_url"
        case imdbID = "imdb_id"
        case tmdbID = "tmdb_id"
        case tvdbID = "tvdb_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        biography = try container.decodeIfPresent(String.self, forKey: .biography) ?? ""
        birthDate = try container.decodeIfPresent(String.self, forKey: .birthDate) ?? ""
        birthplace = try container.decodeIfPresent(String.self, forKey: .birthplace) ?? ""
        deathDate = try container.decodeIfPresent(String.self, forKey: .deathDate) ?? ""
        homepage = try container.decodeIfPresent(String.self, forKey: .homepage) ?? ""
        photoURL = (try container.decodeIfPresent(String.self, forKey: .photoURL)).flatMap(URL.init(string:))
        imdbID = try container.decodeIfPresent(String.self, forKey: .imdbID) ?? ""
        tmdbID = try container.decodeIfPresent(String.self, forKey: .tmdbID) ?? ""
        tvdbID = try container.decodeIfPresent(String.self, forKey: .tvdbID) ?? ""
    }

    /// The life line a page shows: where they were born, and the years they
    /// lived, leaving out anything the server did not send.
    var lifeLine: String {
        var parts: [String] = []
        if !birthplace.isEmpty { parts.append(birthplace) }
        if let years = Self.years(birth: birthDate, death: deathDate) { parts.append(years) }
        return parts.joined(separator: " · ")
    }

    /// `1940`, `1940–2019`, or nothing when no date is known.
    static func years(birth: String, death: String) -> String? {
        let born = year(from: birth)
        let died = year(from: death)
        switch (born, died) {
        case let (born?, died?): return "\(born)–\(died)"
        case let (born?, nil): return born
        default: return nil
        }
    }

    private static func year(from date: String) -> String? {
        guard date.count >= 4, let year = Int(date.prefix(4)) else { return nil }
        return String(year)
    }
}

/// The `listPeople` envelope, for a person search.
nonisolated struct PersonList: Decodable, Sendable {
    let items: [PersonSummary]

    private enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([PersonSummary].self, forKey: .items) ?? []
    }
}

/// A search result: the name and the photo, and what is needed to open it.
nonisolated struct PersonSummary: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let photoURL: URL?
}

extension PersonSummary: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case photoURL = "photo_url"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        photoURL = (try container.decodeIfPresent(String.self, forKey: .photoURL)).flatMap(URL.init(string:))
    }
}

/// One of a person's credited titles, on their page.
///
/// The browse returns the titles themselves; the role a person had in each one
/// is carried by the person document's credits, not by the browse, so a page
/// shows the titles without inventing a role for each.
nonisolated struct PersonCredit: Identifiable, Equatable, Sendable {
    let card: CatalogCard
    var id: String { card.id }
}
