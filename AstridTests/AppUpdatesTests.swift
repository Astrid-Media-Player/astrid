//
//  AppUpdatesTests.swift
//  AstridTests
//
//  The automatic update preference bridge and the bundle's Sparkle policy.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct AppUpdatesTests {
    private final class StubUpdates: AutomaticUpdatePreference {
        var automaticallyChecksForUpdates: Bool

        init(enabled: Bool) {
            automaticallyChecksForUpdates = enabled
        }
    }

    private func makeController(updates: (any AutomaticUpdatePreference)?) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in },
            updates: updates
        )
    }

    @Test
    func settingsBridgeReadsAndWritesSparklesAutomaticCheckPreference() throws {
        let updates = StubUpdates(enabled: true)
        let controller = try makeController(updates: updates)
        defer { controller.stop() }

        let initial = try controller.handleUpdatesCommand(
            WebBridgeCommands.updatesGetAutomaticChecks, [:])
        #expect(initial == .object(["enabled": .bool(true)]))

        let disabled = try controller.handleUpdatesCommand(
            WebBridgeCommands.updatesSetAutomaticChecks, ["enabled": .bool(false)])
        #expect(disabled == .object(["enabled": .bool(false)]))
        #expect(!updates.automaticallyChecksForUpdates)

        let enabled = try controller.handleUpdatesCommand(
            WebBridgeCommands.updatesSetAutomaticChecks, ["enabled": .bool(true)])
        #expect(enabled == .object(["enabled": .bool(true)]))
        #expect(updates.automaticallyChecksForUpdates)
    }

    @Test
    func settingsBridgeValidatesTheUpdatePreferencePayload() throws {
        let controller = try makeController(updates: StubUpdates(enabled: true))
        defer { controller.stop() }

        #expect(throws: WebBridgeError.self) {
            try controller.handleUpdatesCommand(
                WebBridgeCommands.updatesSetAutomaticChecks, ["enabled": .string("false")])
        }
        #expect(throws: WebBridgeError.self) {
            try controller.handleUpdatesCommand(WebBridgeCommands.updatesSetAutomaticChecks, [:])
        }
        #expect(throws: WebBridgeError.self) {
            try controller.handleUpdatesCommand(
                WebBridgeCommands.updatesSetAutomaticChecks,
                ["enabled": .bool(false), "unexpected": .bool(true)])
        }
        #expect(throws: WebBridgeError.self) {
            try controller.handleUpdatesCommand(
                WebBridgeCommands.updatesGetAutomaticChecks, ["enabled": .bool(true)])
        }
    }

    @Test
    func settingsBridgeReportsUnavailableUpdatesWithoutAnUpdater() throws {
        let controller = try makeController(updates: nil)
        defer { controller.stop() }

        #expect(throws: WebBridgeError.self) {
            try controller.handleUpdatesCommand(WebBridgeCommands.updatesGetAutomaticChecks, [:])
        }
    }

    @Test
    func updateCommandsAreRegisteredAsImplemented() {
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.updatesGetAutomaticChecks))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.updatesSetAutomaticChecks))
    }

    @Test
    func bundleChecksOnlyStableSignedUpdatesAndNeverInstallsSilently() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(
            info["SUFeedURL"] as? String
                == "https://github.com/Astrid-Media-Player/astrid/releases/latest/download/appcast.xml")
        #expect(info["SUBetaFeedURL"] == nil)
        #expect(info["SUEnableAutomaticChecks"] as? Bool == true)
        #expect(info["SUAutomaticallyUpdate"] as? Bool == false)
        #expect(info["SUAllowsAutomaticUpdates"] as? Bool == false)
        #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        #expect(info["SURequireSignedFeed"] as? Bool == true)
        #expect(info["SURequireFeedBundleIdentifier"] as? Bool == true)
        #expect(info["SUAllowsPackageUpdates"] as? Bool == false)
        #expect(info["SUEnableInstallerLauncherService"] as? Bool == true)
        let publicKey = try #require(info["SUPublicEDKey"] as? String)
        #expect(!publicKey.isEmpty)
    }
}
