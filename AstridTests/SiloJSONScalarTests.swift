//
//  SiloJSONScalarTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// JSON scalars as `JSONSerialization` hands them over, which is not how they
/// read on the wire. A setup document answering `needs_setup: false` was once
/// rejected as "not a Silo server" because booleans were read via `stringValue`,
/// which gives `"0"` for the boolean singletons.
struct SiloJSONScalarTests {
    private func body(_ json: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    @Test
    func booleansReadAsTheirValueNotTheirNumberString() throws {
        let document = try body(#"{"needs_setup":false,"wizard_completed":true}"#)
        #expect(SiloAPIClient.boolean(document["needs_setup"]) == false)
        #expect(SiloAPIClient.boolean(document["wizard_completed"]) == true)
    }

    @Test
    func numbersAreNotBooleans() throws {
        let document = try body(#"{"needs_setup":0}"#)
        #expect(SiloAPIClient.boolean(document["needs_setup"]) == nil)
    }

    @Test(arguments: [#"{"needs_setup":"false"}"#, #"{"needs_setup":null}"#, "{}"])
    func aMissingBooleansIsNotGuessed(_ json: String) throws {
        #expect(SiloAPIClient.boolean(try body(json)["needs_setup"]) == nil)
    }
}
