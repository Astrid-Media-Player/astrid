//
//  ProbeAgainstLocalServerTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Runs the app's own client against a live server, for example
/// `ASTRID_TEST_SILO_BASE_URL=http://10.10.0.2:8090`. Skipped otherwise, so no
/// test ever needs a server.
///
/// This is the only test that touches the wire. It exists because decoding can
/// only be proven against a real response, and it found a boolean read through
/// `stringValue` that rejected a valid setup document.
struct ProbeAgainstLocalServerTests {
    private static var baseURLSetting: String? {
        ProcessInfo.processInfo.environment["ASTRID_TEST_SILO_BASE_URL"]
    }

    @Test(.enabled(if: baseURLSetting != nil))
    @MainActor
    func theDocumentedDiscoverySequenceDecodesAgainstTheServer() async throws {
        let url = try #require(Self.baseURLSetting.flatMap(URL.init(string:)))
        let client = SiloAPIClient()
        defer { client.invalidate() }

        let support = try await client.checkAPICompatibility(baseURL: url)
        #expect(support == .supported)

        _ = try await client.fetchSetupStatus(baseURL: url)

        // Identity is optional in the app, but it must decode when present.
        let serverID = try await client.fetchServerIdentity(baseURL: url)
        #expect(!serverID.isEmpty)
    }
}
