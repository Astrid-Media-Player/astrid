//
//  WebJSONTextTests.swift
//  AstridTests
//
//  The text the bridge hands to the page has to be the JSON that `Codable`
//  would write, and safe to place inside a JavaScript call.
//

import Foundation
import Testing

@testable import Astrid

struct WebJSONTextTests {
    private func parsed(_ json: WebJSON) throws -> WebJSON {
        let text = try #require(json.javaScriptText)
        return try JSONDecoder().decode(WebJSON.self, from: Data(text.utf8))
    }

    @Test func everyKindOfValueSurvives() throws {
        let tree = WebJSON.object([
            "text": .string("Amélie 🎬"), "empty": .string(""), "yes": .bool(true), "no": .bool(false),
            "one": .number(1), "zero": .number(0), "fraction": .number(0.1), "negative": .number(-12.75),
            "large": .number(1e20), "small": .number(1e-9), "bytes": .number(9_007_199_254_740_991),
            "nothing": .null, "list": .array([.number(1), .array([]), .object([:])])
        ])
        #expect(try parsed(tree) == tree)
    }

    @Test func wholeNumbersHaveNoFraction() {
        #expect(WebJSON.number(42).javaScriptText == "42")
        #expect(WebJSON.number(-3).javaScriptText == "-3")
    }

    @Test func charactersThatEndAStringOrALineAreEscaped() throws {
        let controls = String(String.UnicodeScalarView((0..<0x20).compactMap(Unicode.Scalar.init)))
        let hostile = "\"\\ \(controls) \u{2028}\u{2029} \u{2027}\u{202A} é \u{7F} </script>"
        let text = try #require(WebJSON.object([hostile: .string(hostile)]).javaScriptText)
        #expect(!text.contains("\u{2028}") && !text.contains("\u{2029}"))
        #expect(!text.unicodeScalars.contains { $0.value < 0x20 })
        #expect(try parsed(.object([hostile: .string(hostile)])) == .object([hostile: .string(hostile)]))
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func aNumberJSONCannotWriteSendsNothing(_ value: Double) {
        #expect(WebJSON.array([.number(value)]).javaScriptText == nil)
    }

    /// The tree used to be built by `JSONDecoder`, which keeps booleans and
    /// numbers apart.
    @Test func encodedValuesKeepTheirKind() throws {
        struct Payload: Encodable {
            let enabled = true
            let disabled = false
            let one = 1
            let zero = 0
            let ratio = 0.5
            let name = "1"
            let missing: String? = nil
        }
        #expect(try WebJSON.encode(Payload()) == .object([
            "enabled": .bool(true), "disabled": .bool(false), "one": .number(1), "zero": .number(0),
            "ratio": .number(0.5), "name": .string("1")
        ]))
        #expect(try WebJSON.encode("alone") == .string("alone"))
        #expect(try WebJSON.encode(true) == .bool(true))
    }

    @Test func timestampsAndDigestsKeepTheirForm() {
        #expect(Date(timeIntervalSince1970: 1_767_323_045.678).iso8601Milliseconds == "2026-01-02T03:04:05.678Z")
        #expect(Date(timeIntervalSince1970: 1_767_323_045.9996).iso8601Milliseconds == "2026-01-02T03:04:06.000Z")
        #expect(Date(timeIntervalSince1970: 1_767_323_045).iso8601Seconds == "2026-01-02T03:04:05Z")
        #expect([UInt8]([0x00, 0x0F, 0xA0, 0xFF]).hexString == "000fa0ff")
    }
}
