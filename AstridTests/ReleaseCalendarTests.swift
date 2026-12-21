import Foundation
import Testing
@testable import Astrid

struct ReleaseCalendarTests {
    @Test func monthWindow() throws {
        let base = try #require(URL(string: "https://example.test/silo"))
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        func url(_ month: String) throws -> URL {
            try ReleaseCalendar.requestURL(
                baseURL: base, month: month, filter: .following, libraryID: "a&b", timezone: zone
            )
        }
        let request = try url("2024-02")
        #expect(request.path == "/silo/api/v2/calendar")
        let query = try #require(URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.contains(URLQueryItem(name: "start", value: "2024-02-01")))
        #expect(query.contains(URLQueryItem(name: "end", value: "2024-02-29")))
        #expect(query.contains(URLQueryItem(name: "timezone", value: zone.identifier)))
        #expect(query.contains(URLQueryItem(name: "library_id", value: "a&b")))
        #expect(query.contains(URLQueryItem(name: "filter", value: "following")))
        #expect(throws: URLError.self) { try url("2026-13") }
    }

    @Test func calendarFixture() throws {
        // contracts/api/v2/fixtures/get_calendar_ok.json
        let data = Data(#"""
        {
          "events": [
            {
              "date": "2026-01-09",
              "items": [
                {
                  "content_id": "episode:severance-s02e01",
                  "type": "episode",
                  "title": "Severance",
                  "episode_title": "Premiere",
                  "series_id": "series:severance",
                  "season_number": 2,
                  "episode_number": 1,
                  "air_date": "2026-01-09",
                  "air_time": "21:00",
                  "air_at": "2026-01-10T02:00:00.000Z",
                  "air_timezone": "America/New_York",
                  "local_air_date": "2026-01-09",
                  "poster_url": "https://s3.example.test/poster.jpg",
                  "watched": false,
                  "badges": [
                    "season_premiere"
                  ]
                },
                {
                  "content_id": "movie:heat-1995",
                  "type": "movie",
                  "title": "Heat",
                  "air_date": "2026-01-09",
                  "local_air_date": "2026-01-09",
                  "watched": true,
                  "badges": []
                }
              ]
            }
          ]
        }
        """#.utf8)
        let result = try JSONDecoder().decode(ReleaseCalendar.self, from: data)
        let day = try #require(result.events.first)
        #expect(day.date == "2026-01-09")
        #expect(day.items.first?.seriesID == "series:severance")
        #expect(day.items.first?.airAt == "2026-01-10T02:00:00.000Z")
        #expect(day.items.last?.watched == true)
        #expect(day.items.last?.posterURL == nil)
    }
}
