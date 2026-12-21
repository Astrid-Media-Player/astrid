//
//  AstridTests.swift
//  AstridTests
//
//  Created by Lewis Larsen on 13/12/2026.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

struct AstridTests {

    @Test
    @MainActor
    func verifiedServerPersistsInMemory() throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: SavedServer.self, configurations: configuration)
        let context = ModelContext(container)
        let server = SavedServer(verified: try makeVerifiedServer(url: "https://silo.test", serverID: "server-1"))

        context.insert(server)
        try context.save()

        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.count == 1)
        #expect(servers.first?.serverID == "server-1")
        #expect(servers.first?.baseURL == "https://silo.test")
    }

    @Test
    @MainActor
    func onlyOneServerIsTheCurrentOne() throws {
        let container = try ModelContainer(for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let first = SavedServer(verified: try makeVerifiedServer(url: "https://one.test", serverID: "one"))
        first.isLastUsed = true
        context.insert(first)
        let second = SavedServer(verified: try makeVerifiedServer(url: "https://two.test", serverID: "two"))
        context.insert(second)

        // What the connection model does when it keeps a server.
        first.isLastUsed = false
        second.isLastUsed = true
        try context.save()

        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.filter(\.isLastUsed).map(\.serverID) == ["two"])
    }

    @Test
    @MainActor
    func aServerWithoutAnIdentityIsGroupedByItsAddress() throws {
        let container = try ModelContainer(for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let url = try #require(URL(string: "http://10.10.0.2:8090"))
        let address = try #require(ServerAddress(url))
        let server = SavedServer(verified: VerifiedServer(address: address, needsSetup: false, serverID: nil))
        context.insert(server)
        try context.save()

        #expect(server.deploymentKey == "address:http://10.10.0.2:8090")
        #expect(server.serverID == nil)
    }

    private func makeVerifiedServer(url: String, serverID: String) throws -> VerifiedServer {
        let url = try #require(URL(string: url))
        let address = try #require(ServerAddress(url))
        return VerifiedServer(address: address, needsSetup: false, serverID: serverID)
    }
}
