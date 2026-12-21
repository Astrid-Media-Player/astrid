//
//  PersonTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// A person's page, and the series context an episode row carries.
struct PersonTests {
    @Test
    func theOfficialPersonFixtureDecodes() throws {
        let person = try JSONDecoder().decode(PersonDetail.self, from: PersonFixture.person)
        #expect(person.id == "7")
        #expect(person.name == "Al Pacino")
        #expect(person.biography == "Actor")
        #expect(person.birthplace == "New York")
        #expect(person.photoURL == URL(string: "https://cdn.example/people/7.jpg"))
        #expect(person.homepage == "")
        #expect(person.imdbID == "")
        #expect(person.tmdbID == "1158")
        #expect(person.tvdbID == "")
    }

    @Test
    func externalLinksDecodeWhenPresent() throws {
        let person = try JSONDecoder().decode(PersonDetail.self, from: Data(#"""
        {
          "id":"7","name":"Al Pacino","bio":"Actor","birth_date":"1940-04-25","birthplace":"New York",
          "death_date":"","homepage":"https://example.com/al","imdb_id":"nm0000199","tmdb_id":"1158",
          "tvdb_id":"12345","photo_url":"https://cdn.example/people/7.jpg"
        }
        """#.utf8))
        #expect(person.homepage == "https://example.com/al")
        #expect(person.imdbID == "nm0000199")
        #expect(person.tmdbID == "1158")
        #expect(person.tvdbID == "12345")
    }

    /// The life line names where they were born and the years they lived,
    /// leaving out what the server did not send.
    @Test
    func theLifeLineJoinsPlaceAndYears() {
        #expect(PersonDetail.years(birth: "1940-04-25", death: "") == "1940")
        #expect(PersonDetail.years(birth: "1940-04-25", death: "2019-01-02") == "1940–2019")
        #expect(PersonDetail.years(birth: "", death: "") == nil)
    }

    /// A credit may name no person record, and then the actor cannot be opened.
    @Test
    func aCreditWithoutAPersonCannotBeOpened() throws {
        let detail = try JSONDecoder().decode(TitleDetail.self, from: TitleFixture.movie)
        let withID = try #require(detail.cast.first { $0.name == "Al Pacino" })
        #expect(withID.personID == "7")

        let nameless = try JSONDecoder().decode(
            TitleDetail.self,
            from: Data(#"""
            {"content_id":"movie:x","type":"movie","title":"X","cast":[{"name":"Someone","character":"Role","order":0}],"genres":[]}
            """#.utf8)
        )
        #expect(nameless.cast.first?.personID == nil)
    }

    @Test
    func thePersonPathsAreTheDocumentedOnes() throws {
        let base = try #require(URL(string: "http://10.10.0.2:8090"))
        #expect(
            PersonRequestURL.person(personID: "7", baseURL: base).absoluteString
                == "http://10.10.0.2:8090/api/v2/catalog/people/7"
        )
        let credits = try #require(URLComponents(
            url: PersonRequestURL.credits(personID: "7", baseURL: base), resolvingAgainstBaseURL: false
        ))
        #expect(credits.path == "/api/v2/catalog")
        let items = Dictionary(uniqueKeysWithValues: (credits.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["source"] == "person")
        #expect(items["person_id"] == "7")
    }
}

/// Loading a person, including the case the contract calls "not visible".
@MainActor
struct PersonModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: PersonStub) -> PersonModel {
        PersonModel(client: client, personID: "7", knownName: "Al Pacino", scope: { self.scope() })
    }

    @Test
    func aPersonLoadsWithTheirCredits() async {
        let client = PersonStub()
        let person = model(client)

        await person.load()

        #expect(person.loading == .loaded)
        #expect(person.person?.name == "Al Pacino")
        #expect(person.credits.map(\.title) == ["Heat"])
    }

    /// `404` from `getPerson` means the profile can see none of their credits.
    /// That is an answer, not a failure, and it must not blame the server.
    @Test
    func aPersonTheProfileCannotSeeIsUnavailableNotBroken() async {
        let client = PersonStub()
        await client.hidePerson()
        let person = model(client)

        await person.load()

        #expect(person.loading == .unavailable)
        #expect(await client.creditCalls == 0, "no credits to list for someone invisible")
    }

    /// The person still shows when their filmography fails.
    @Test
    func failedCreditsLeaveThePersonStanding() async {
        let client = PersonStub()
        await client.failCredits()
        let person = model(client)

        await person.load()

        #expect(person.loading == .loaded)
        #expect(person.person?.name == "Al Pacino")
        #expect(person.credits.isEmpty)
    }
}

/// An episode row names the series it belongs to.
@MainActor
struct EpisodeSeriesContextTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    /// The episode list carries no series name; the page supplies it, so a row
    /// is never a title without a show.
    @Test
    func episodesAreLabelledWithTheirSeries() async {
        let client = TitleStub(series: TitleFixture.series, episodes: EpisodeFixture.seasonEpisodes)
        let episodes = SeasonEpisodesModel(
            client: client,
            seriesID: "series:severance",
            seriesTitle: "Severance",
            seasons: [],
            scope: { self.scope() }
        )
        // A season must be open to read one; the model takes the season itself.
        let season = SeasonSummary(
            id: "s1", seasonNumber: 1, title: "Season 1", episodeCount: 2,
            airDate: "", overview: "", posterURL: nil
        )
        let opened = SeasonEpisodesModel(
            client: client,
            seriesID: "series:severance",
            seriesTitle: "Severance",
            seasons: [season],
            scope: { self.scope() }
        )
        _ = episodes
        await opened.toggle(season)

        #expect(opened.episodes.map(\.seriesTitle) == ["Severance", "Severance"])
    }
}

/// The contract's `get_person_ok` fixture.
enum PersonFixture {
    static let person = Data(#"""
    {
      "id": "7",
      "name": "Al Pacino",
      "bio": "Actor",
      "birth_date": "1940-04-25",
      "birthplace": "New York",
      "photo_url": "https://cdn.example/people/7.jpg",
      "tmdb_id": "1158"
    }
    """#.utf8)
}

/// A stand-in for the person reads.
actor PersonStub: PersonReading {
    private var personHidden = false
    private var creditsShouldFail = false
    private(set) var creditCalls = 0

    func hidePerson() { personHidden = true }
    func failCredits() { creditsShouldFail = true }

    func person(personID: String, _ scope: ProfileScope) async throws -> PersonDetail {
        if personHidden {
            throw SiloAPIError.problem(
                SiloProblem(
                    type: "https://siloserver.org/docs/api/v2/problems/not_found",
                    title: "Not Found", status: 404, detail: "", instance: ""
                )
            )
        }
        return try JSONDecoder().decode(PersonDetail.self, from: PersonFixture.person)
    }

    func credits(personID: String, _ scope: ProfileScope) async throws -> [CatalogCard] {
        creditCalls += 1
        if creditsShouldFail { throw SiloAPIError.network(URLError(.timedOut)) }
        return [
            CatalogCard(
                id: "movie:heat-1995", kind: "movie", title: "Heat", seriesTitle: nil, seriesID: nil, year: 1995,
                overview: "", genres: [], posterURL: nil, backdropURL: nil,
                positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
                episodeNumber: nil, seasonNumber: nil, userState: nil
            )
        ]
    }
}
