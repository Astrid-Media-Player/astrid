//
//  SavedServerTests.swift
//  AstridTests
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct SavedServerTests {
    @Test
    func verifiedServerPersistsInMemory() throws {
        let container = try ModelContainer(for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let verified = try makeVerifiedServer(url: "https://silo.test:8443/silo")

        context.insert(SavedServer(verified: verified))
        try context.save()

        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.count == 1)
        #expect(servers.first?.baseURL == "https://silo.test:8443/silo")
        #expect(servers.first?.serverID == verified.serverID)
    }

    /// One deployment, two addresses: the identity makes them one record. The
    /// model performs this match, because the grouping key is derived and not
    /// stored (a new mandatory attribute cannot be migrated into old records).
    @Test
    func oneDeploymentIsOneRecord() async throws {
        let context = try makeContext()
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe(identity: "one-deployment")))
        model.input.address = "lan.test"
        model.input.transport = .https
        model.connect(modelContext: context)
        await model.waitForConnection()
        model.input.address = "example.test"
        model.connect(modelContext: context)
        await model.waitForConnection()

        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.count == 1)
        #expect(servers.first?.deploymentKey == "one-deployment")
        #expect(servers.first?.addressKey == "https://example.test")
    }

    @Test
    func aServerThatLaterGainsAnIdentityKeepsItsOneRecord() async throws {
        let context = try makeContext()
        let url = try #require(URL(string: "http://10.10.0.2:8090"))
        let address = try #require(ServerAddress(url))
        let original = SavedServer(verified: VerifiedServer(address: address, needsSetup: false, serverID: nil))
        original.lastProfileID = "remembered"
        context.insert(original)
        try context.save()
        let originalID = original.persistentModelID

        let model = ServerConnectionModel(
            connector: ServerConnector(probe: StubSiloProbe(identity: "gained-later"))
        )
        model.input.address = "10.10.0.2:8090"
        model.input.transport = .http
        model.connect(modelContext: context)
        await model.waitForConnection()

        let servers = try ModelContext(context.container).fetch(FetchDescriptor<SavedServer>())
        #expect(servers.count == 1)
        let updated = try #require(servers.first)
        #expect(updated.persistentModelID == originalID)
        #expect(updated.deploymentKey == "gained-later")
        #expect(updated.lastProfileID == "remembered")
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func makeVerifiedServer(url: String) throws -> VerifiedServer {
        let url = try #require(URL(string: url))
        let address = try #require(ServerAddress(url))
        return VerifiedServer(address: address, needsSetup: false, serverID: "3f2a9d5e-6b1c-4c7e-9a0d-2f4b8c1e7a35")
    }
}
