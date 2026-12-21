//
//  LibraryTerminology.swift
//  Astrid
//
//  The words Astrid shows for library types ("Movies", "TV", "Shows") follow
//  the names the person gave their libraries in Silo: a movies library called
//  "Films" makes the server's "Recently Added Movies" read "Recently Added
//  Films", and a TV library called "TV Shows" makes "Recently Added TV" read
//  "Recently Added TV Shows".
//
//  Silo sends each section with its own `title_key` and `title_args` while the
//  title is the server's text (a built-in row name or a generated library row
//  such as `home.section.recentlyAddedIn` with `{"library": "Films"}`). The
//  generated rows already carry the library name; the built-in home rows use
//  the generic wording ("Movies", "TV"). This helper rewrites only those
//  built-in category-worded messages with the profile's library name of the
//  matching type, keeps the server's own title everywhere else, and falls back
//  to the server's title when the library name is missing or blank.
//

import Foundation

/// The terminology for the acting profile's libraries, used to word section
/// titles that name a library type.
nonisolated struct LibraryTerminology: Equatable, Sendable {
    /// The profile's movies library name, when it has a movies library.
    let movies: String?
    /// The profile's TV library name, when it has one.
    let shows: String?
    /// The profile's audiobooks, ebooks and manga library names, when present.
    let audiobooks: String?
    let ebooks: String?
    let manga: String?

    init(libraries: [Library]) {
        func name(of kind: Library.Kind) -> String? {
            let value = libraries.first { $0.kind == kind }?.name
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        movies = name(of: .movies)
        shows = name(of: .tvShows)
        audiobooks = name(of: .other("audiobooks"))
        ebooks = name(of: .other("ebooks"))
        manga = name(of: .other("manga"))
    }

    init(
        movies: String? = nil,
        shows: String? = nil,
        audiobooks: String? = nil,
        ebooks: String? = nil,
        manga: String? = nil
    ) {
        self.movies = movies
        self.shows = shows
        self.audiobooks = audiobooks
        self.ebooks = ebooks
        self.manga = manga
    }

    /// The title a row shows: the server's keyed message with the profile's
    /// library name in place of the generic category word, or the server's own
    /// `title` when there is nothing to substitute.
    func displayTitle(
        title: String,
        titleKey: String?,
        titleArgs: [String: String]?
    ) -> String {
        guard let titleKey else { return title }
        // Generated library rows carry the library name in `title_args`; the
        // server's title already words them with the name.
        if let args = titleArgs, !args.isEmpty {
            return serverTitle(title, titleKey: titleKey, titleArgs: args) ?? title
        }
        guard let template = Self.templates[titleKey] else { return title }
        let resolved = template.replacingOccurrences(of: "{movies}", with: movies ?? "Movies")
            .replacingOccurrences(of: "{shows}", with: shows ?? "TV")
            .replacingOccurrences(of: "{audiobooks}", with: audiobooks ?? "Audiobooks")
            .replacingOccurrences(of: "{ebooks}", with: ebooks ?? "Ebooks")
            .replacingOccurrences(of: "{manga}", with: manga ?? "Manga")
        return resolved
    }

    /// A keyed message that has placeholders filled from `titleArgs`; the
    /// server's own title is authoritative when it differs from the template
    /// (the server may word a row differently), so only templates whose
    /// resulting text matches the server's English are rewritten.
    private func serverTitle(
        _ title: String,
        titleKey: String,
        titleArgs: [String: String]
    ) -> String? {
        guard let template = Self.argTemplates[titleKey] else { return nil }
        var result = template
        for (name, value) in titleArgs {
            result = result.replacingOccurrences(of: "{\(name)}", with: value)
        }
        guard !result.contains("{") else { return nil }
        return result
    }

    /// The built-in section keys whose English names a library type. The
    /// wording follows the Silo translation catalog (`home.section.*`).
    static let templates: [String: String] = [
        "home.section.recentlyAddedMovies": "Recently Added {movies}",
        "home.section.recentlyAddedTv": "Recently Added {shows}",
        "home.section.recentlyReleasedMovies": "Recently Released {movies}",
        "home.section.recentlyAddedAudiobooks": "Recently Added {audiobooks}",
        "home.section.recentlyAddedEbooks": "Recently Added {ebooks}",
        "home.section.recentlyAddedManga": "Recently Added {manga}",
        "home.section.recentlyReleasedAudiobooks": "Recently Released {audiobooks}",
        "home.section.recentlyReleasedEbooks": "Recently Released {ebooks}",
        "home.section.recentlyReleasedManga": "Recently Released {manga}",
        "home.section.topRatedMovies": "Top Rated {movies}",
        "home.section.topRatedTv": "Top Rated {shows}",
        "home.section.discoverPopularMovies": "Popular {movies}",
        "home.section.discoverPopularSeries": "Popular {shows}",
        "home.section.discoverTrendingMovies": "Trending {movies}",
        "home.section.discoverTrendingSeries": "Trending {shows}",
        "home.section.discoverUpcomingMovies": "Upcoming {movies}",
        "home.section.discoverOnAirSeries": "On Air {shows}",
        "home.section.returningShows": "Returning {shows}"
    ]

    /// Generated library rows whose message has a `{library}` placeholder.
    static let argTemplates: [String: String] = [
        "home.section.recentlyAddedIn": "Recently Added in {library}",
        "home.section.recentlyReleasedIn": "Recently Released in {library}",
        "home.section.recentlyReleasedEpisodesIn": "Recently Released Episodes in {library}"
    ]
}

extension HomeSection {
    /// The row's title with the profile's library names in place of the
    /// generic category words ("Recently Added Films" for a "Films" library).
    func displayTitle(with terminology: LibraryTerminology) -> String {
        terminology.displayTitle(title: title, titleKey: titleKey, titleArgs: titleArgs)
    }

    /// The row with its title re-worded for the profile's libraries. The
    /// server's `title` stays as sent; only the displayed title changes.
    func withDisplayTitle(_ terminology: LibraryTerminology) -> HomeSection {
        let display = displayTitle(with: terminology)
        guard display != title else { return self }
        return HomeSection(
            id: id,
            sectionType: sectionType,
            title: display,
            titleKey: titleKey,
            titleArgs: titleArgs,
            isFeatured: isFeatured,
            isCustom: isCustom,
            items: items,
            collections: collections,
            hasMore: hasMore,
            libraryID: libraryID
        )
    }
}
