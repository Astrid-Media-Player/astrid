import Foundation

/// getCalendar groups releases by the viewer's local date. Keep those days
/// intact even when an episode's UTC instant falls on another date.
nonisolated struct ReleaseCalendar: Codable, Sendable {
    struct Day: Codable, Sendable {
        let date: String
        let items: [Event]
    }

    struct Event: Codable, Sendable {
        let contentID: String
        let seriesID: String?
        let type: String
        let title: String
        let episodeTitle: String?
        let season: Int?
        let episode: Int?
        var posterURL: String?
        let watched: Bool
        let badges: [String]
        let airAt: String?
        let airTime: String?
        let airTimezone: String?

        enum CodingKeys: String, CodingKey {
            case type, title, watched, badges
            case contentID = "content_id", seriesID = "series_id"
            case episodeTitle = "episode_title", season = "season_number", episode = "episode_number"
            case posterURL = "poster_url", airAt = "air_at", airTime = "air_time", airTimezone = "air_timezone"
        }
    }

    let events: [Day]

    /// Returns the same calendar with artwork poster paths resolved against
    /// the acting server so the web view can load them from `file://`.
    func resolvingArtwork(against baseURL: URL?) -> ReleaseCalendar {
        ReleaseCalendar(events: events.map { day in
            Day(date: day.date, items: day.items.map { event in
                var resolved = event
                resolved.posterURL = ArtworkURLResolver.displayString(
                    event.posterURL, against: baseURL)
                return resolved
            })
        })
    }

    enum Filter: String {
        case following, trending, everything
    }

    static func requestURL(
        baseURL: URL, month: String, filter: Filter, libraryID: String?, timezone: TimeZone
    ) throws -> URL {
        let calendar = Calendar(identifier: .gregorian)
        guard month.count == 7, let year = Int(month.prefix(4)), (1000...9999).contains(year),
              let number = Int(month.suffix(2)), (1...12).contains(number),
              month == String(format: "%04d-%02d", year, number),
              let first = calendar.date(from: DateComponents(year: year, month: number, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first)?.count else {
            throw URLError(.badURL)
        }
        var query = [
            URLQueryItem(name: "start", value: month + "-01"),
            URLQueryItem(name: "end", value: "\(month)-\(days)"),
            URLQueryItem(name: "filter", value: filter.rawValue),
            URLQueryItem(name: "timezone", value: timezone.identifier)
        ]
        if let libraryID { query.append(URLQueryItem(name: "library_id", value: libraryID)) }
        return SiloRequestURL.make(entryPoint: .calendar, baseURL: baseURL).appending(queryItems: query)
    }
}
