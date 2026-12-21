//
//  SiloContractDecodingTests.swift
//  AstridTests
//
//  Decodes Silo Server's own committed contract fixtures, so Astrid is tested
//  against the published v2 shapes rather than an invented example.
//

import Foundation
import Testing

@testable import Astrid

struct SiloContractDecodingTests {
    @Test
    func serverIdentityFixtureCarriesTheDeploymentIdentity() throws {
        let document = try document(.serverIdentityOK)
        #expect(document["server_id"] as? String == "3f2a9d5e-6b1c-4c7e-9a0d-2f4b8c1e7a35")
    }

    @Test
    func systemInfoFixtureReportsAPIMajorTwo() throws {
        let document = try document(.systemInfoOK)
        #expect(document["api_major"] as? Int == 2)
        #expect(document["links"] is [String: Any])
    }

    @Test
    func setupStatusFixtureSaysSetupIsNotNeeded() throws {
        let document = try document(.setupStatusOK)
        #expect(document["needs_setup"] as? Bool == false)
    }

    @Test
    func problemFixturesDecodeIntoStableIdentifiers() throws {
        let authProblem = try JSONDecoder().decode(SiloProblem.self, from: SiloContractFixture.authenticationRequired.data())
        #expect(authProblem.code == "authentication_required")
        #expect(authProblem.status == 401)
        #expect(authProblem.isSiloContractProblem)

        let notFound = try JSONDecoder().decode(SiloProblem.self, from: SiloContractFixture.notFound.data())
        #expect(notFound.code == "not_found")
        #expect(notFound.status == 404)
    }

    @Test
    func anHTMLErrorPageIsNotMistakenForASiloProblem() {
        let problem = SiloProblem(type: "about:blank", title: "Not Found", status: 404, detail: "", instance: "")
        #expect(!problem.isSiloContractProblem)
    }

    @Test
    func aProblemMissingRequiredMembersIsMalformed() throws {
        let data = try Data("{\"status\": 404}".utf8)
        let decode: () throws -> SiloProblem = { try JSONDecoder().decode(SiloProblem.self, from: data) }
        #expect(throws: DecodingError.self) { try decode() }
    }

    private func document(_ fixture: SiloContractFixture) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: try fixture.data())
        return try #require(object as? [String: Any])
    }
}
