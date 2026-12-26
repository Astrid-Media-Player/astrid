//
//  AppMenuCommandTests.swift
//  AstridTests
//
//  The native menu commands reach the hosted interface as `app.command`
//  bridge events, and the Help destinations point to Astrid's project and Silo
//  Server's website.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// Serialized: every controller observes the shared `NotificationCenter`, so
/// two tests running at once would each receive the other's posted menu
/// commands and the event counts would interleave.
@MainActor
@Suite(.serialized)
struct AppMenuCommandTests {
    private func makeController() throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
    }

    private func decodeEvent(_ payload: WebJSON?, as type: WebAppCommandPayload.Type) throws -> WebAppCommandPayload {
        try #require(payload).decode(WebAppCommandPayload.self)
    }

    /// Lets the main queue deliver the notification observer's callback.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        try? await Task.sleep(for: .milliseconds(20))
    }

    /// Each menu command is forwarded as a typed `app.command` event with the
    /// same name the account menu uses.
    @Test
    func menuCommandsAreForwardedAsBridgeEvents() async throws {
        let controller = try makeController()
        defer { controller.stop() }
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        for command in [AppCommand.settings, .switchProfile, .signOut, .search, .favorites] {
            AppMenuDispatch.post(command)
        }
        await drainMainQueue()

        #expect(events.count == 5)
        #expect(events.allSatisfy { $0.0 == WebBridgeEvents.command })
        let payloads = try events.map { try decodeEvent($0.1, as: WebAppCommandPayload.self) }
        #expect(payloads.map(\.command) == ["settings", "switchProfile", "signOut", "search", "favorites"])
        #expect(payloads.allSatisfy { $0.schema == WebAppCommandPayload.schemaVersion })
    }

    /// A notification that is not a known menu command is ignored.
    @Test
    func unrelatedNotificationsAreIgnored() async throws {
        let controller = try makeController()
        defer { controller.stop() }
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        NotificationCenter.default.post(name: .astridAppCommand, object: "not-a-command")
        NotificationCenter.default.post(name: .astridAppCommand, object: nil)
        await drainMainQueue()

        #expect(events.isEmpty)
    }

    /// Stopping the controller removes the menu observer, so a torn-down window
    /// never receives commands. (`stop()` also emits a playback-state event;
    /// only menu commands are counted here.)
    @Test
    func stopRemovesTheMenuObserver() async throws {
        let controller = try makeController()
        var commands = 0
        controller.emit = { event, _ in
            if event == WebBridgeEvents.command { commands += 1 }
        }
        AppMenuDispatch.post(.settings)
        await drainMainQueue()
        #expect(commands == 1)

        controller.stop()
        AppMenuDispatch.post(.settings)
        await drainMainQueue()
        #expect(commands == 1)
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
