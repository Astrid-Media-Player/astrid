//
//  ContentRatingGuidanceTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct ContentRatingGuidanceTests {
    @Test
    func mpaPG13CarriesTheOfficialDefinitionAndAdvisoryNature() throws {
        let guidance = try #require(ContentRatingInterpreter.guidance(for: "PG-13"))
        #expect(guidance.original == "PG-13")
        #expect(guidance.status == .recognised)
        #expect(guidance.possibilities.isEmpty)
        let detail = try #require(guidance.rating)
        #expect(detail.system == .mpa)
        #expect(detail.authority == "Motion Picture Association (MPA)")
        #expect(detail.country == "United States")
        #expect(detail.medium == .film)
        #expect(detail.classification == "PG-13")
        #expect(detail.summary.contains("Parents strongly cautioned"))
        #expect(detail.summary.contains("under 13"))
        #expect(detail.enforcement == .advisory)
        #expect(detail.restriction == nil)
    }

    @Test
    func mpaRestrictiveRatingsAreVoluntaryCinemaPoliciesNotLaw() throws {
        let restricted = try #require(ContentRatingInterpreter.guidance(for: "R")?.rating)
        #expect(restricted.system == .mpa)
        #expect(restricted.enforcement == .voluntaryCinema)
        #expect(try #require(restricted.restriction).contains("Under 17"))
        #expect(try #require(restricted.restriction).contains("parent or adult guardian"))

        let nc17 = try #require(ContentRatingInterpreter.guidance(for: "NC-17")?.rating)
        #expect(nc17.system == .mpa)
        #expect(nc17.enforcement == .voluntaryCinema)
        #expect(nc17.minimumAge == 18)
        #expect(try #require(nc17.restriction).contains("17 and under"))
    }

    @Test
    func bbfcRatingsAreUnitedKingdomFilmClassifications() throws {
        let universal = try #require(ContentRatingInterpreter.guidance(for: "U")?.rating)
        #expect(universal.system == .bbfc)
        #expect(universal.country == "United Kingdom")
        #expect(universal.medium == .film)
        #expect(universal.enforcement == .advisory)
        #expect(universal.minimumAge == nil)

        let bbfcPG = try #require(ContentRatingInterpreter.guidance(for: "PG")?.possibilities.first {
            $0.system == .bbfc
        })
        #expect(bbfcPG.enforcement == .advisory)
        #expect(bbfcPG.guidance == "Parental guidance recommended.")

        let twelveA = try #require(ContentRatingInterpreter.guidance(for: "12A")?.rating)
        #expect(twelveA.system == .bbfc)
        #expect(twelveA.minimumAge == 12)
        #expect(twelveA.enforcement == .legal)
        #expect(try #require(twelveA.restriction).contains("accompanied by an adult"))

        let fifteen = try #require(ContentRatingInterpreter.guidance(for: "15")?.rating)
        #expect(fifteen.system == .bbfc)
        #expect(fifteen.minimumAge == 15)
        #expect(fifteen.enforcement == .legal)
        #expect(try #require(fifteen.restriction).contains("cinema"))

        let r18 = try #require(ContentRatingInterpreter.guidance(for: "R18")?.rating)
        #expect(r18.system == .bbfc)
        #expect(r18.enforcement == .legal)
        #expect(try #require(r18.restriction).contains("licensed sex shops"))
    }

    @Test
    func fskRatingsAreGermanClassificationsWithCinemaAccompanimentRule() throws {
        let fsk12 = try #require(ContentRatingInterpreter.guidance(for: "FSK 12")?.rating)
        #expect(fsk12.system == .fsk)
        #expect(fsk12.country == "Germany")
        #expect(fsk12.minimumAge == 12)
        #expect(fsk12.enforcement == .legal)
        #expect(try #require(fsk12.restriction).contains("6 and over"))
        #expect(try #require(fsk12.restriction).contains("accompanied"))

        let zero = try #require(ContentRatingInterpreter.guidance(for: "FSK 0")?.rating)
        #expect(zero.classification == "FSK 0")
        #expect(zero.minimumAge == nil)

        let sixteen = try #require(ContentRatingInterpreter.guidance(for: "16")?.rating)
        #expect(sixteen.system == .fsk)
        #expect(sixteen.minimumAge == 16)
    }

    @Test
    func australianRatingsDistinguishAdvisoryAndLegallyRestricted() throws {
        let mature = try #require(ContentRatingInterpreter.guidance(for: "M")?.rating)
        #expect(mature.system == .acb)
        #expect(mature.country == "Australia")
        #expect(mature.minimumAge == 15)
        #expect(mature.enforcement == .advisory)
        #expect(mature.guidance == "Recommended for ages 15 and over.")

        let ma15 = try #require(ContentRatingInterpreter.guidance(for: "MA 15+")?.rating)
        #expect(ma15.system == .acb)
        #expect(ma15.minimumAge == 15)
        #expect(ma15.enforcement == .legal)
        #expect(try #require(ma15.restriction).contains("parent or adult guardian"))

        let r18 = try #require(ContentRatingInterpreter.guidance(for: "R 18+")?.rating)
        #expect(r18.enforcement == .legal)
        #expect(r18.minimumAge == 18)

        let x18 = try #require(ContentRatingInterpreter.guidance(for: "X 18+")?.rating)
        #expect(x18.restriction?.contains("ACT and Northern Territory") == true)
    }

    @Test
    func usTelevisionRatingsAreTelevisionGuidelinesNotMpaFilmRatings() throws {
        let tvMA = try #require(ContentRatingInterpreter.guidance(for: "TV-MA")?.rating)
        #expect(tvMA.system == .usTv)
        #expect(tvMA.authority == "TV Parental Guidelines Monitoring Board")
        #expect(tvMA.country == "United States")
        #expect(tvMA.medium == .television)
        #expect(tvMA.enforcement == .advisory)
        #expect(tvMA.summary.contains("under 17"))

        let tvY7FV = try #require(ContentRatingInterpreter.guidance(for: "TV-Y7-FV")?.rating)
        #expect(tvY7FV.minimumAge == 7)
        #expect(tvY7FV.summary.contains("fantasy violence"))

        let filmR = try #require(ContentRatingInterpreter.guidance(for: "R")?.rating)
        #expect(filmR.medium == .film)
        #expect(filmR.system == .mpa)
    }

    @Test
    func tvContentDescriptorsKeepTheBaseRatingGuidance() throws {
        let detail = try #require(ContentRatingInterpreter.guidance(for: "TV-14-V")?.rating)
        #expect(detail.system == .usTv)
        #expect(detail.classification == "TV-14")
        #expect(detail.summary.contains("under 14"))
        #expect(detail.summary.contains("V (violence)"))

        let multiple = try #require(ContentRatingInterpreter.guidance(for: "TV-PG-DLSV")?.rating)
        #expect(multiple.classification == "TV-PG")
        #expect(multiple.summary.contains("D (suggestive dialogue)"))
        #expect(multiple.summary.contains("L (coarse language)"))
        #expect(multiple.summary.contains("S (sexual situations)"))
        #expect(multiple.summary.contains("V (violence)"))

        let mature = try #require(ContentRatingInterpreter.guidance(for: "TV-MA-LSV")?.rating)
        #expect(mature.classification == "TV-MA")
        #expect(mature.summary.contains("L (coarse language)"))
    }

    @Test
    func invalidTvDescriptorCombinationsAreNotGivenOfficialGuidance() {
        for raw in ["TV-Y7-V", "TV-14-FV", "TV-MA-D", "TV-G-V", "TV-Y-L", "TV-14-VV"] {
            let guidance = ContentRatingInterpreter.guidance(for: raw)
            #expect(guidance?.status == .unrecognised, "\(raw) should not be recognised")
            #expect(guidance?.rating == nil)
        }
    }

    @Test
    func qualifiedTvDescriptorsStillResolveWithinTheUsTvSystem() throws {
        let qualified = try #require(
            ContentRatingInterpreter.guidance(for: "USTV:TV-14-V")?.rating)
        #expect(qualified.system == .usTv)
        #expect(qualified.classification == "TV-14")
        #expect(qualified.summary.contains("V (violence)"))

        let countryQualified = try #require(
            ContentRatingInterpreter.guidance(for: "US:TV-PG-L")?.rating)
        #expect(countryQualified.system == .usTv)
        #expect(countryQualified.summary.contains("L (coarse language)"))

        #expect(ContentRatingInterpreter.guidance(for: "UK:TV-14-V")?.status == .unrecognised)
    }

    @Test
    func sharedLabelsAreAmbiguousRatherThanAssignedToOneCountry() throws {
        let parentalGuidance = try #require(ContentRatingInterpreter.guidance(for: "PG"))
        #expect(parentalGuidance.status == .ambiguous)
        #expect(parentalGuidance.rating == nil)
        #expect(Set(parentalGuidance.possibilities.map(\.system)) == [.bbfc, .mpa, .acb])
        #expect(
            Set(parentalGuidance.possibilities.map(\.country))
                == ["United Kingdom", "United States", "Australia"])

        let general = try #require(ContentRatingInterpreter.guidance(for: "G"))
        #expect(general.status == .ambiguous)
        #expect(Set(general.possibilities.map(\.system)) == [.mpa, .acb])

        let twelve = try #require(ContentRatingInterpreter.guidance(for: "12"))
        #expect(twelve.status == .ambiguous)
        #expect(Set(twelve.possibilities.map(\.system)) == [.bbfc, .fsk])

        let eighteen = try #require(ContentRatingInterpreter.guidance(for: "18"))
        #expect(eighteen.status == .ambiguous)
        #expect(Set(eighteen.possibilities.map(\.system)) == [.bbfc, .fsk])
    }

    @Test
    func explicitQualifiersDisambiguateWithoutCrossSystemConversion() throws {
        #expect(ContentRatingInterpreter.guidance(for: "US:PG-13")?.rating?.system == .mpa)
        #expect(ContentRatingInterpreter.guidance(for: "GB:15")?.rating?.system == .bbfc)
        #expect(ContentRatingInterpreter.guidance(for: "UK 12")?.rating?.system == .bbfc)
        #expect(ContentRatingInterpreter.guidance(for: "DE:12")?.rating?.system == .fsk)
        #expect(ContentRatingInterpreter.guidance(for: "DE:FSK 16")?.rating?.system == .fsk)
        #expect(ContentRatingInterpreter.guidance(for: "AU:MA 15+")?.rating?.system == .acb)
        #expect(ContentRatingInterpreter.guidance(for: "US:TV-MA")?.rating?.system == .usTv)
        #expect(ContentRatingInterpreter.guidance(for: "US:15")?.status == .unrecognised)
    }

    @Test
    func unknownAndUnratedValuesArePreservedWithoutInventedGuidance() throws {
        for raw in ["XYZ", "Not Rated", "Unrated", "NR"] {
            let guidance = try #require(ContentRatingInterpreter.guidance(for: raw))
            #expect(guidance.original == raw)
            #expect(guidance.status == .unrecognised)
            #expect(guidance.rating == nil)
            #expect(guidance.possibilities.isEmpty)
        }
    }

    @Test
    func missingRatingHasNoGuidanceAndCasePreservesOriginal() throws {
        #expect(ContentRatingInterpreter.guidance(for: "") == nil)
        #expect(ContentRatingInterpreter.guidance(for: "   ") == nil)

        let lowercase = try #require(ContentRatingInterpreter.guidance(for: " pg-13 "))
        #expect(lowercase.original == " pg-13 ")
        #expect(lowercase.rating?.classification == "PG-13")
    }
}
