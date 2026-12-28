//
//  AppMenuCommandTests.swift
//  AstridTests
//
//  The menu bar and Dock commands reach the hosted interface as `app.command`
//  bridge events when it can act on them, and the Help destinations point to Astrid's project and Silo
//  Server's website.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct AppMenuCommandTests {
    /// Search, Favourites and Switch Profile read the server. Settings,
    /// Downloads, Back and Sign Out still work through an outage.
    @Test
    func commandsAreOfferedWhereTheInterfaceCanAnswer() {
        func offered(_ stage: WebAppStateSnapshot.Stage, reachable: Bool) -> [AppCommand] {
            [AppCommand.settings, .search, .favorites, .downloads, .back, .switchProfile, .signOut]
                .filter { $0.isAvailable(at: stage, serverIsReachable: reachable) }
        }
        #expect(offered(.home, reachable: true) == [
            .settings, .search, .favorites, .downloads, .back, .switchProfile, .signOut
        ])
        #expect(offered(.home, reachable: false) == [.settings, .downloads, .back, .signOut])
        #expect(offered(.profilePicker, reachable: true) == [.signOut])
        #expect(offered(.signIn, reachable: true).isEmpty)
        #expect(offered(.connection, reachable: true).isEmpty)
    }

    /// A dimmed item's shortcut can still arrive before the menu updates.
    @Test
    func aCommandTheInterfaceCannotAnswerIsDropped() throws {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        defer { controller.stop() }
        var commands = 0
        controller.emit = { event, _ in
            if event == WebBridgeEvents.command { commands += 1 }
        }
        #expect(!controller.accepts(.settings))
        controller.perform(.settings)
        #expect(commands == 0)
    }

    /// The interface says when a page is open, which is what Back is dimmed by.
    @Test
    func theInterfaceReportsWhetherThereIsAPageToLeave() async throws {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        defer { controller.stop() }
        #expect(!controller.canGoBack)
        _ = try await controller.handleMacCommand(WebBridgeCommands.macSetCanGoBack, ["canGoBack": .bool(true)])
        #expect(controller.canGoBack)
        #expect(!controller.accepts(.back), "Only Home has pages to leave")
        await #expect(throws: WebBridgeError.self) {
            try await controller.handleMacCommand(WebBridgeCommands.macSetCanGoBack, ["canGoBack": .string("yes")])
        }
    }

    /// The Help destinations are the Astrid repository and Silo Server's site.
    @Test
    func helpURLsPointToTheProjectAndSiloServer() {
        #expect(AstridApp.astridHelpURL.absoluteString == "https://github.com/Astrid-Media-Player/astrid")
        #expect(AstridApp.siloServerWebsiteURL.absoluteString == "https://siloserver.org/")
    }

    /// What's New opens the release tagged for the given version.
    @Test
    func releaseNotesURLPointsToTheVersionTag() {
        #expect(
            AstridApp.releaseNotesURL(version: "0.5.0").absoluteString
                == "https://github.com/Astrid-Media-Player/astrid/releases/tag/v0.5.0")
    }

    /// The command payload round-trips with the documented wire shape.
    @Test
    func appCommandPayloadRoundTripsWithCamelCaseKeys() throws {
        let payload = WebAppCommandPayload(command: "switchProfile")
        let object = try Self.asObject(try Self.encode(payload))
        #expect(object["schema"] as? String == "app.command.v1")
        #expect(object["command"] as? String == "switchProfile")
        let decoded = try JSONDecoder().decode(WebAppCommandPayload.self, from: try Self.encode(payload))
        #expect(decoded == payload)
    }

    // MARK: - Encoding helpers

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    private static func asObject(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
