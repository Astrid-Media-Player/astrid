//
//  WebContentRatingPayloadTests.swift
//  AstridTests
//
//  Locks the typed bridge shape of content-rating guidance and checks that the
//  title and card payload builders attach it.
//

import Foundation
import Testing

@testable import Astrid

struct WebContentRatingPayloadTests {
    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    private static func asObject(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        return object as? [String: Any] ?? [:]
    }

    private static func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    @Test
    func recognisedGuidanceUsesCamelCaseBridgeKeysAndRoundTrips() throws {
        let native = try #require(ContentRatingInterpreter.guidance(for: "PG-13"))
        let payload = WebContentRatingGuidance(native)
        #expect(try Self.roundTrip(payload) == payload)

        let object = try Self.asObject(Self.encode(payload))
        #expect(object["original"] as? String == "PG-13")
        #expect(object["status"] as? String == "recognised")
        #expect((object["possibilities"] as? [Any])?.isEmpty == true)
        let rating = try #require(object["rating"] as? [String: Any])
        #expect(rating["system"] as? String == "mpa")
        #expect(rating["authority"] as? String == "Motion Picture Association (MPA)")
        #expect(rating["country"] as? String == "United States")
        #expect(rating["medium"] as? String == "film")
        #expect(rating["classification"] as? String == "PG-13")
        #expect((rating["summary"] as? String)?.contains("Parents strongly cautioned") == true)
        #expect(rating["enforcement"] as? String == "advisory")
        #expect(rating["guidance"] == nil)
        #expect(rating["minimumAge"] == nil)
        #expect(rating["restriction"] == nil)
    }

    @Test
    func ambiguousGuidanceShipsPossibilitiesWithoutAGuessedRating() throws {
        let native = try #require(ContentRatingInterpreter.guidance(for: "PG"))
        let payload = WebContentRatingGuidance(native)
        let object = try Self.asObject(Self.encode(payload))
        #expect(object["status"] as? String == "ambiguous")
        #expect(object["rating"] == nil)
        let possibilities = try #require(object["possibilities"] as? [[String: Any]])
        #expect(possibilities.count == 3)
        #expect(Set(possibilities.compactMap { $0["system"] as? String }) == ["bbfc", "mpa", "acb"])
        #expect(try Self.roundTrip(payload) == payload)
    }

    @Test
    func unrecognisedGuidancePreservesTheOriginalString() throws {
        let native = try #require(ContentRatingInterpreter.guidance(for: "Mystery"))
        let payload = WebContentRatingGuidance(native)
        let object = try Self.asObject(Self.encode(payload))
        #expect(object["original"] as? String == "Mystery")
        #expect(object["status"] as? String == "unrecognised")
        #expect(object["rating"] == nil)
        #expect((object["possibilities"] as? [Any])?.isEmpty == true)
    }

    @MainActor
    @Test
    func catalogCardsCarryGuidanceForTheirContentRatingOverlay() throws {
        let data = Data(#"{"content_id":"movie:heat","type":"movie","content_rating":"PG-13"}"#.utf8)
        let card = try JSONDecoder().decode(CatalogCard.self, from: data)
        let payload = WebFeatureMapper.card(card)
        #expect(payload.contentRatingGuidance?.original == "PG-13")
        #expect(payload.contentRatingGuidance?.status == .recognised)
        #expect(payload.contentRatingGuidance?.rating?.system == .mpa)
    }

    @MainActor
    @Test
    func titleDetailPayloadCarriesNativeGuidanceForItsContentRating() async throws {
        let base = try #require(URL(string: "http://10.0.0.2:8090"))
        let scope = ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let model = TitleDetailModel(
            client: TitleStub(movie: TitleFixture.movie),
            itemID: "movie:heat-1995",
            scope: { scope },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        await model.load()
        let detail = try #require(model.detail)
        let payload = WebSessionController.titleDetail(detail, model: model)
        #expect(payload.contentRating == "R")
        #expect(payload.contentRatingGuidance?.original == "R")
        #expect(payload.contentRatingGuidance?.rating?.system == .mpa)
        #expect(payload.contentRatingGuidance?.rating?.enforcement == .voluntaryCinema)
    }
}
