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
    private func discoveryClient() -> SiloAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SiloStubProtocol.self]
        return SiloAPIClient(diagnostics: SiloDiagnostics(), configuration: configuration)
    }

    @Test
    func discoveryReadsThePublishedFixturesWithoutCredentials() async throws {
        let fixtures: [SiloContractFixture] = [.systemInfoOK, .setupStatusOK, .serverIdentityOK]
        let host = try SiloStubHost(fixtures.map {
            .json(200, try #require(String(bytes: $0.data(), encoding: .utf8)))
        })
        defer { host.tearDown() }
        let client = discoveryClient()
        #expect(try await client.checkAPICompatibility(baseURL: host.baseURL) == .supported)
        #expect(try await client.fetchSetupStatus(baseURL: host.baseURL) == false)
        #expect(try await client.fetchServerIdentity(baseURL: host.baseURL) == "3f2a9d5e-6b1c-4c7e-9a0d-2f4b8c1e7a35")
        #expect(host.captured.map { $0.url.path } == [
            "/api/v2/system/info", "/api/v2/system/setup", "/api/v2/system/identity"
        ])
        for request in host.captured {
            #expect(request.method == "GET")
            #expect(request.header("Authorization") == nil)
            #expect(request.header("X-Profile-Token") == nil)
        }
    }

    @Test(arguments: [
        "0.24.0", "1.0.0-beta.1", "1.0.0-rc.1", "ce6a0f53", "ce6a0f53+dirty", "1.0.0-rc.1+dirty", "unavailable"
    ])
    func serverBuildIsDiagnosticOnly(version: String) async throws {
        let fixture = try #require(String(bytes: SiloContractFixture.systemInfoOK.data(), encoding: .utf8))
        let body = fixture.replacingOccurrences(of: "unavailable", with: version)
        let host = SiloStubHost([.json(200, body)])
        defer { host.tearDown() }
        let client = discoveryClient()
        #expect(try await client.checkAPICompatibility(baseURL: host.baseURL) == .supported)

        let info = try JSONDecoder().decode(SystemInfo.self, from: Data(body.utf8))
        let settings = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: SettingsManifest(revision: 1, definitions: []),
            effective: EffectiveSettings(items: []),
            info: info
        )
        #expect(settings.server.version == version)

        let store = ServerDiagnosticStore()
        store.record(apiMajor: info.apiMajor, serverVersion: info.serverVersion)
        var snapshot = AstridDiagnosticsTestSupport.normalSnapshot()
        snapshot.server.serverVersion = store.current().serverVersion
        let lines = AstridDiagnosticReport.format(snapshot).split(separator: "\n")
        #expect(lines.contains("Server version: \(version)"))
        #expect(lines.contains("Astrid: 0.3.2 (5)"))
    }

    @Test
    func discoveryRejectsMalformedSuccessBodiesAndHTMLFailures() async {
        let host = SiloStubHost([
            .json(200, "[]"),
            .json(200, #"{"needs_setup":1}"#),
            .json(200, #"{"server_id":""}"#),
            .json(502, "<html>Bad gateway</html>", contentType: "text/html")
        ])
        defer { host.tearDown() }
        let client = discoveryClient()
        await #expect(throws: SiloAPIError.undecodableResponse(.systemInfo)) {
            try await client.checkAPICompatibility(baseURL: host.baseURL)
        }
        await #expect(throws: SiloAPIError.undecodableResponse(.setupStatus)) {
            try await client.fetchSetupStatus(baseURL: host.baseURL)
        }
        await #expect(throws: SiloAPIError.undecodableResponse(.serverIdentity)) {
            try await client.fetchServerIdentity(baseURL: host.baseURL)
        }
        await #expect(throws: SiloAPIError.malformedProblem(statusCode: 502)) {
            try await client.fetchServerIdentity(baseURL: host.baseURL)
        }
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
    func aGenericProblemIsNotMistakenForASiloProblem() {
        let problem = SiloProblem(type: "about:blank", title: "Not Found", status: 404, detail: "", instance: "")
        #expect(!problem.isSiloContractProblem)
    }

    @Test
    func aProblemMissingRequiredMembersIsMalformed() throws {
        let data = Data("{\"status\": 404}".utf8)
        let decode: () throws -> SiloProblem = { try JSONDecoder().decode(SiloProblem.self, from: data) }
        #expect(throws: DecodingError.self) { try decode() }
    }
}
