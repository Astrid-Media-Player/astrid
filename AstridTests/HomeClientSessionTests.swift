//
//  HomeClientSessionTests.swift
//  AstridTests
//
//  Page models each make a client. They share connections, so a client going
//  away must not end the session under the others.
//

import Foundation
import Testing

@testable import Astrid

struct HomeClientSessionTests {
    @Test func aReleasedClientLeavesTheSharedSessionUsable() async {
        // Nothing listens on this port: the request must fail to connect. A
        // request on an ended session raises an exception instead.
        let scope = ProfileScope(
            baseURL: URL(string: "http://127.0.0.1:9") ?? URL(fileURLWithPath: "/"),
            accessToken: "token", profileID: "p1", profileToken: nil)
        do { _ = HomeClient(diagnostics: SiloDiagnostics()) }
        await #expect(throws: SiloAPIError.self) {
            _ = try await HomeClient(diagnostics: SiloDiagnostics()).libraries(scope)
        }
    }
}
