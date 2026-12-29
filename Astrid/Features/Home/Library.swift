//
//  Library.swift
//  Astrid
//
//  Fields shared by the profile-scoped `listUserLibraries` response and
//  the admin-only `listLibraries` scan snapshot.
//

import Foundation

/// One library, with scan information available only to administrators.
nonisolated struct Library: Identifiable, Equatable, Sendable {
    let id: String
    let name: String

    enum Kind: Equatable, Sendable {
        case movies
        case tvShows
        case audiobooks
        case other(String)
    }

    let kind: Kind
    /// `last_scanned_at`: when a scan of the library last finished. Absent
    /// until the first scan completes; a full library scan advances it, so a
    /// change tells a client that a running scan finished.
    let lastScannedAt: String?

    init(id: String, name: String, kind: Kind, lastScannedAt: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.lastScannedAt = lastScannedAt
    }

    /// A symbol for the sidebar, from the library's kind.
    var systemImage: String {
        switch kind {
        case .movies: "film"
        case .tvShows: "tv"
        case .audiobooks: "headphones"
        case .other: "square.stack"
        }
    }
}

extension Library: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case type
        case lastScannedAt = "last_scanned_at"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        lastScannedAt = try container.decodeIfPresent(String.self, forKey: .lastScannedAt)
        // The contract calls this free-form until the vocabulary is ratified,
        // so an unknown kind is kept rather than refused.
        switch try container.decodeIfPresent(String.self, forKey: .type)?.lowercased() {
        case "audiobooks": kind = .audiobooks
        case "movies", "movie": kind = .movies
        case "series", "tv", "tvshows", "shows": kind = .tvShows
        case let other?: kind = .other(other)
        case nil: kind = .other("")
        }
    }
}

/// Both library listings return an unpaginated items collection.
nonisolated struct LibraryList: Decodable, Sendable {
    let items: [Library]

    private enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([Library].self, forKey: .items) ?? []
    }
}
