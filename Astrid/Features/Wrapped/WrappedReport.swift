//
//  WrappedReport.swift
//  Astrid
//
//  Silo Wrapped as the server reports it: what a profile may open, and one
//  year of viewing. The server owns every total and highlight.
//

import Foundation

/// `getWrappedCapabilities`.
nonisolated struct WrappedCapabilities: Decodable, Equatable, Sendable {
    let state: String
    let allowed: Bool
    /// Absent on a server or session that cannot claim seasonal invitations.
    let invitations: Bool?

    var isAvailable: Bool { state == "available" && allowed }
}

/// `getWrapped`. The server omits a highlight that no viewing earned, so an
/// absent field means "no such highlight" and never zero.
///
/// Read with `WrappedReport.decoder`, which maps Silo's snake_case members to
/// these names. The bridge then sends them as they are, in camelCase.
nonisolated struct WrappedReport: Codable, Equatable, Sendable {
    struct Title: Codable, Equatable, Sendable {
        let title: String
        /// `movie` or `series`.
        let kind: String
        let year: Int?
        var posterUrl: String?
        let watchSeconds: Double?
        let episodes: Int?
        let watches: Int?
        /// The local date, `YYYY-MM-DD` in the report's time zone.
        let day: String?
        /// 1 for January through 12 for December.
        let month: Int?
    }

    struct Import: Codable, Equatable, Sendable {
        let source: String
        let completedAt: String
    }

    let year: Int
    let watchSeconds: Double
    let estimated: Bool
    let activeDays: Int
    let busiestDay: String?
    let busiestDaySeconds: Double
    /// Watch seconds from January through December, zeroes included.
    let months: [Double]
    let movies: Int
    let episodes: Int
    /// The earliest visible stream across all years, not only this one.
    let firstWatchedAt: String?
    let imports: [Import]

    var firstTitle: Title?
    var latestTitle: Title?
    var topMovies: [Title]?
    var topSeries: [Title]?
    var monthlyWinners: [Title]?
    var episodeRun: Title?
    var rewatch: Title?
    var originTitle: Title?
    let actor: String?
    let actorTitles: Int?
    var actorPhotoUrl: String?
    var actorWorks: [Title]?
    let genre: String?
    var genreTitle: Title?
    let decade: Int?
    var decadeTitle: Title?
    let longestStreak: Int?
    let streakStart: String?
    var streakTitle: Title?
    let premiereEpisodes: Int?
    var premiereTitle: Title?
    let seasonNumber: Int?
    let seasonDays: Int?
    var seasonTitle: Title?
    var episodeGroupLabel: String?
    let series: Int?
    let seriesSampled: Int?
    /// 1 for Monday through 7 for Sunday.
    let weekday: Int?
    let weekdaySeconds: Double?
    let usualHour: Int?

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    /// The same report with its artwork addressed against the acting server.
    func resolvingArtwork(against baseURL: URL) -> WrappedReport {
        func resolve(_ title: Title) -> Title {
            var title = title
            title.posterUrl = ArtworkURLResolver.displayString(title.posterUrl, against: baseURL)
            return title
        }
        var report = self
        report.episodeGroupLabel = EpisodeGroupNaming.label(number: seasonNumber)
        report.actorPhotoUrl = ArtworkURLResolver.displayString(actorPhotoUrl, against: baseURL)
        for path in [
            \WrappedReport.firstTitle, \.latestTitle, \.episodeRun, \.rewatch, \.originTitle, \.genreTitle,
            \.decadeTitle, \.streakTitle, \.premiereTitle, \.seasonTitle
        ] {
            report[keyPath: path] = report[keyPath: path].map(resolve)
        }
        for path in [\WrappedReport.topMovies, \.topSeries, \.monthlyWinners, \.actorWorks] {
            report[keyPath: path] = report[keyPath: path]?.map(resolve)
        }
        return report
    }
}

/// The years Silo Wrapped works in, by the viewer's local date. They are
/// Gregorian whichever calendar the Mac displays.
nonisolated enum WrappedYear {
    private static func components(_ date: Date, _ timeZone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year, .month, .day], from: date)
    }

    static func current(on date: Date, timeZone: TimeZone) -> Int {
        components(date, timeZone).year ?? 0
    }

    /// The recap the season invites people to: 17 December through 16 January,
    /// with January looking back at the year before. Nil outside the season.
    static func invited(on date: Date, timeZone: TimeZone) -> Int? {
        let parts = components(date, timeZone)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        if month == 12, day >= 17 { return year }
        if month == 1, day <= 16 { return year - 1 }
        return nil
    }
}
