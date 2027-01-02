//
//  ServerConnectionModelTests.swift
//  AstridTests
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct ServerConnectionModelTests {
    @Test
    func malformedPortIsRefused() throws {
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        model.input.address = "silo.test"
        model.input.port = "99999"
        model.connect(modelContext: try makeContext())

        #expect(model.isConnecting == false)
        #expect(model.errorMessage?.contains("1 to 65535") == true)
        #expect(model.inputFailure?.fields == [.port])

        model.edit(.init(address: "10.10.0.2", port: "8090"))
        #expect(model.inputFailure == nil)
        #expect(model.connectedServer == nil)
    }

    @Test
    func emptyAddressIsRefused() throws {
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        model.input.address = "  "
        model.connect(modelContext: try makeContext())
        #expect(model.errorMessage?.contains("Enter the IP address") == true)
        #expect(model.inputFailure?.fields == [.address])

        model.input.address = "silo.test"
        #expect(model.errorMessage == nil)
        #expect(model.inputFailure == nil)
    }

    @Test
    func aCancelledAttemptLeavesTheNextOneRunning() async throws {
        let context = try makeContext()
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        model.input.address = "silo.test"
        model.connect(modelContext: context)
        model.cancel()
        model.connect(modelContext: context)
        await model.waitForResult()
        #expect(model.connectedServer != nil)
        #expect(!model.isConnecting)
    }

    /// The last event has to describe the finished attempt, or the screen
    /// would go on connecting.
    @Test
    func aFailedAttemptIsPublishedAsFinished() async throws {
        let controller = WebSessionController(modelContext: try makeContext(), openExternal: { _ in })
        defer { controller.stop() }
        controller.connectionModel = ServerConnectionModel(
            connector: ServerConnector(probe: StubSiloProbe(failingURLs: ["https://silo.test"])))
        controller.observeConnection()
        var updates: [WebConnectionState] = []
        controller.emit = { name, payload in
            if name == WebBridgeEvents.connectionChanged, let state = try? payload?.decode(WebConnectionState.self) {
                updates.append(state)
            }
        }
        _ = try await controller.handle(
            command: WebBridgeCommands.connect, payload: ["address": .string("https://silo.test")])
        await controller.connectionModel?.waitForResult()
        for _ in 0..<20 where updates.last?.isConnecting != false { await Task.yield() }

        #expect(updates.last?.isConnecting == false)
        #expect(updates.last?.errorMessage != nil)
        #expect(updates.last?.errorFields == [])
    }

    @Test
    func aBlankAddressIsExplainedRatherThanRefusedByTheBridge() async throws {
        let controller = WebSessionController(modelContext: try makeContext(), openExternal: { _ in })
        defer { controller.stop() }
        controller.connectionModel = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        let reply = try await controller.handle(command: WebBridgeCommands.connect, payload: ["address": .string("")])
        #expect(try reply?.decode(WebConnectionState.self).errorFields == [.address])
    }

    @Test
    func explicitHTTPRaisesTheUnencryptedWarning() {
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        model.input.address = "10.0.0.5"
        model.input.transport = .http
        model.refreshPreview()
        #expect(model.transportNotice == .unencryptedHTTP)

        model.input.transport = .https
        model.refreshPreview()
        #expect(model.transportNotice == nil)
    }

    @Test
    func automaticHTTPIsDistinctFromAnExplicitHTTPAddress() {
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        model.input.address = "192.168.1.20"
        model.refreshPreview()
        #expect(model.transportNotice == .automaticHTTP)
    }

    /// The reported failure only fits one candidate, so the screen has to say
    /// which address answered and which was never reached.
    @Test
    func aFailedAttemptMarksTheAddressThatAnswered() async throws {
        let model = ServerConnectionModel(
            connector: ServerConnector(probe: StubSiloProbe(failingURLs: ["https://10.0.0.5:9000", "http://10.0.0.5:9000"]))
        )
        model.input.address = "10.0.0.5"
        model.input.port = "9000"
        model.connect(modelContext: try makeContext())
        await model.waitForConnection()

        #expect(model.errorMessage?.contains("Nothing answered") == true)
        #expect(model.inputFailure?.fields == [])
        #expect(model.attempts.map(\.address.absoluteString) == ["https://10.0.0.5:9000", "http://10.0.0.5:9000"])
        #expect(model.attempts.map(\.outcome) == [
            .failed(.network(URLError(.cannotConnectToHost))),
            .failed(.network(URLError(.cannotConnectToHost)))
        ])
    }

    @Test
    func theAddressThatConnectsIsMarkedAfterTheOneThatDidNot() async throws {
        // A typed port tries HTTPS then HTTP on that same port.
        let model = ServerConnectionModel(
            connector: ServerConnector(probe: StubSiloProbe(failingURLs: ["https://10.0.0.5:9000"]))
        )
        model.input.address = "10.0.0.5"
        model.input.port = "9000"
        model.connect(modelContext: try makeContext())
        await model.waitForConnection()

        #expect(model.errorMessage == nil)
        #expect(model.attempts.map(\.address.absoluteString) == ["https://10.0.0.5:9000", "http://10.0.0.5:9000"])
        #expect(model.attempts.map(\.outcome) == [.failed(.network(URLError(.cannotConnectToHost))), .connected])
    }

    @Test
    func aLaterAddressThatNeverRanIsMarkedSkipped() async throws {
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        model.input.address = "10.0.0.5"
        model.input.port = "9000"
        model.connect(modelContext: try makeContext())
        await model.waitForConnection()

        #expect(model.attempts.map(\.address.absoluteString) == ["https://10.0.0.5:9000", "http://10.0.0.5:9000"])
        #expect(model.attempts.map(\.outcome) == [.connected, .skipped])
    }

    /// The server the log showed: info and setup answer over HTTP, the
    /// identity document is not available. That is still a usable server.
    @Test
    func aServerWithoutAnIdentityStillConnects() async throws {
        let context = try makeContext()
        let model = ServerConnectionModel(
            connector: ServerConnector(probe: StubSiloProbe(failingURLs: ["https://10.10.0.2"], failingKeys: ["server_id"]))
        )
        model.input.address = "10.10.0.2"
        model.connect(modelContext: context)
        await model.waitForConnection()

        #expect(model.errorMessage == nil)
        #expect(model.connectedServer?.serverID == nil)
        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.map(\.baseURL) == ["http://10.10.0.2:8090"])
        #expect(servers.map(\.serverID) == [nil])
        #expect(servers.map(\.deploymentKey) == ["address:http://10.10.0.2:8090"])
    }

    @Test
    func connectingSavesTheVerifiedAddressAsTheCurrentServer() async throws {
        let context = try makeContext()
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe()))
        model.input.address = "silo.test"
        model.input.transport = .https
        model.connect(modelContext: context)
        await model.waitForConnection()

        #expect(model.errorMessage == nil)
        #expect(model.connectedServer?.needsSetup == false)
        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.map(\.baseURL) == ["https://silo.test"])
        #expect(servers.map(\.isLastUsed) == [true])
    }

    @Test
    func anAddressHeldByAnotherDeploymentIsNotOverwritten() async throws {
        let context = try makeContext()
        let saved = SavedServer(verified: try verifiedServer(url: "https://silo.test", serverID: "saved-server"))
        context.insert(saved)
        try context.save()

        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe(identity: "a-different-server")))
        model.input.address = "silo.test"
        model.input.transport = .https
        model.connect(modelContext: context)
        await model.waitForConnection()

        #expect(model.showsAddressConflict)
        #expect(model.connectedServer == nil)
        #expect(saved.serverID == "saved-server")
        #expect(try context.fetch(FetchDescriptor<SavedServer>()).count == 1)
    }

    @Test
    func anExistingDeploymentCannotTakeAnotherServersAddress() async throws {
        let context = try makeContext()
        for id in ["one", "two"] {
            context.insert(SavedServer(verified: try verifiedServer(url: "https://\(id).test", serverID: id)))
        }
        try context.save()
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe(identity: "two")))
        model.input.address = "one.test"
        model.input.transport = .https
        model.connect(modelContext: context)
        await model.waitForConnection()
        #expect(model.showsAddressConflict)
        let records = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(Set(records.map(\.addressKey)) == ["https://one.test", "https://two.test"])
    }

    @Test
    func theSameDeploymentAtANewAddressUpdatesItsOneRecord() async throws {
        let context = try makeContext()
        let saved = SavedServer(verified: try verifiedServer(url: "https://old.test", serverID: "same-server"))
        context.insert(saved)
        try context.save()

        var retired: [String] = []
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe(identity: "same-server"))) {
            retired.append($0)
        }
        model.input.address = "new.test"
        model.input.transport = .https
        model.connect(modelContext: context)
        await model.waitForConnection()

        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.count == 1)
        #expect(servers.first?.baseURL == "https://new.test")
        #expect(retired == ["https://old.test"])
    }

    @Test
    func failedAddressSaveDoesNotRetireThePreviousCredentials() async throws {
        let context = try makeContext()
        let saved = SavedServer(verified: try verifiedServer(url: "https://old.test", serverID: "same-server"))
        context.insert(saved)
        try context.save()

        var retired: [String] = []
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe(identity: "same-server"))) {
            retired.append($0)
        }
        model.saveHandler = { _ in throw NSError(domain: "test", code: 1) }
        model.input.address = "new.test"
        model.input.transport = .https
        model.connect(modelContext: context)
        await model.waitForConnection()

        #expect(model.connectedServer == nil)
        #expect(retired.isEmpty)
        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.first?.baseURL == "https://old.test")

        model.saveHandler = { try $0.save() }
        model.connect(modelContext: context)
        await model.waitForConnection()
        #expect(retired == ["https://old.test"])
        #expect(try context.fetch(FetchDescriptor<SavedServer>()).first?.baseURL == "https://new.test")
    }

    @Test
    func unreachableServerNamesNothingListening() throws {
        let message = ServerConnectionMessage.describe(
            .connectionFailed(url: URL(filePath: "/server"), failure: .network(URLError(.cannotConnectToHost)))
        )
        #expect(message.contains("Nothing answered"))
    }

    @Test
    func switchingAndForgettingKeepSessionsSeparateAcrossLaunches() throws {
        let context = try makeContext()
        let first = SavedServer(verified: try verifiedServer(url: "https://one.test", serverID: "one"))
        let second = SavedServer(verified: try verifiedServer(url: "https://two.test", serverID: "two"))
        context.insert(first)
        context.insert(second)
        let store = StubCredentialStore()
        let registry = ServerRegistry(context: context, credentials: store)
        for server in [first, second] {
            try store.save(StoredCredentials(accessToken: server.addressKey, refreshToken: "ref"), for: server.addressKey)
            try registry.select(server)
        }
        let relaunched = ModelContext(context.container)
        let records = try relaunched.fetch(FetchDescriptor<SavedServer>())
        #expect(records.filter(\.isLastUsed).map(\.serverID) == ["two"])
        #expect(store.saved.count == 2)
        let session = try registry.forget(second)
        #expect(session?.credentials.accessToken == second.addressKey)
        #expect(session?.serverID == "two")
        #expect(first.isLastUsed)
        #expect(Array(store.saved.keys) == [first.addressKey])
        try registry.forget(first)
        #expect(store.saved.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<SavedServer>()) == 0)
    }

    @Test
    func aServerWhoseSessionCannotBeRemovedStaysListed() throws {
        let context = try makeContext()
        let server = SavedServer(verified: try verifiedServer(url: "https://one.test", serverID: "one"))
        context.insert(server)
        try context.save()
        let registry = ServerRegistry(context: context, credentials: LockedCredentialStore())
        #expect(throws: CredentialStoreError.unwritable) { try registry.forget(server) }
        #expect(try context.fetchCount(FetchDescriptor<SavedServer>()) == 1)
    }

    @Test
    func managerListsPublicAddressesAndSwitchesOnlyToKnownServers() async throws {
        let context = try makeContext()
        let controller = WebSessionController(modelContext: context, openExternal: { _ in })
        defer { controller.stop() }
        let server = SavedServer(verified: try verifiedServer(url: "https://one.test", serverID: "one"))
        context.insert(server)
        try context.save()
        let rows = try await controller.manageServers(["action": .string("list")])
        #expect(rows == .array([.object(["address": .string(server.baseURL), "active": .bool(false)])]))
        await #expect(throws: WebBridgeError.self) {
            try await controller.manageServers(["action": .string("switch"), "address": .string("https://unknown.test")])
        }
        #expect(!controller.reloadServer)
        _ = try await controller.manageServers(["action": .string("switch"), "address": .string(server.baseURL)])
        #expect(controller.reloadServer)
        #expect(server.isLastUsed)
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    private func verifiedServer(url: String, serverID: String) throws -> VerifiedServer {
        let url = try #require(URL(string: url))
        let address = try #require(ServerAddress(url))
        return VerifiedServer(address: address, needsSetup: false, serverID: serverID)
    }
}

private nonisolated struct LockedCredentialStore: CredentialStoring {
    func credentials(for serverKey: String) throws -> StoredCredentials? { nil }
    func save(_ credentials: StoredCredentials, for serverKey: String) throws {}
    func remove(for serverKey: String) throws { throw CredentialStoreError.unwritable }
}

extension ServerConnectionModel {
    /// The screen's state is private to its task; tests wait for the attempt it
    /// started to report back, bounded so a stuck stub fails the test.
    func waitForConnection(timeoutSeconds: Double = 5) async {
        let deadline = ContinuousClock.now + .seconds(timeoutSeconds)
        while isConnecting, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

extension ServerConnectionModelTests {
    @Test
    func unfinishedSetupStaysInConnectionUntilTheServerIsReady() async throws {
        let context = try makeContext()
        let controller = WebSessionController(modelContext: context, openExternal: { _ in })
        defer { controller.stop() }
        let model = ServerConnectionModel(connector: ServerConnector(probe: StubSiloProbe(needsSetup: true)))
        controller.connectionModel = model
        controller.observeConnection()
        _ = try await controller.handle(
            command: WebBridgeCommands.connect, payload: ["address": .string("https://silo.test")])
        await model.waitForResult()
        controller.connectionChanged()

        #expect(controller.currentStage == .connection)
        #expect(controller.connectionState(model).connectedServer?.needsSetup == true)
        #expect(try context.fetch(FetchDescriptor<SavedServer>()).isEmpty)
    }

    @Test
    func managerOnlyReadsPublicNamesForSavedAddresses() async throws {
        let context = try makeContext()
        let controller = WebSessionController(modelContext: context, openExternal: { _ in })
        defer { controller.stop() }
        let server = SavedServer(verified: try verifiedServer(url: "https://one.test/silo", serverID: "one"))
        context.insert(server)
        try context.save()
        let request: [String: WebJSON] = ["action": .string("name"), "address": .string(server.baseURL)]
        controller.readServerName = { _ in throw URLError(.timedOut) }
        await #expect(throws: WebBridgeError.self) {
            try await controller.manageServers(["action": .string("name"), "address": .string("https://unknown.test")])
        }
        #expect(try await controller.manageServers(request) == .null)
        controller.readServerName = { _ in "  " }
        #expect(try await controller.manageServers(request) == .null)
        controller.readServerName = { url in
            #expect(url.absoluteString == "https://one.test/silo")
            return " Living\n Room "
        }
        #expect(try await controller.manageServers(request) == .string("Living Room"))
        controller.readServerName = { _ in throw URLError(.timedOut) }
        #expect(try await controller.manageServers(request) == .string("Living Room"))
        #expect(!controller.reloadServer)
        #expect(!server.isLastUsed)
    }
}
