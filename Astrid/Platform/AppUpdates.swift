//
//  AppUpdates.swift
//  Astrid
//
//  Sparkle's standard updater and the Mac-local automatic check preference.
//

import Combine
import Foundation
import Sparkle
import SwiftUI

/// The automatic update check preference shared with the Settings bridge.
@MainActor
protocol AutomaticUpdatePreference: AnyObject {
    var automaticallyChecksForUpdates: Bool { get set }
}

/// Owns Sparkle's standard updater controller.
///
/// Sparkle presents its own native update dialog (available version, release
/// notes and Install/Later choices), download progress, verification,
/// installation and relaunch. Astrid never downloads or installs an update
/// without the viewer approving it.
@MainActor
final class AppUpdates: AutomaticUpdatePreference {
    private let controller: SPUStandardUpdaterController
    private var hasStarted = false

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    var updater: SPUUpdater {
        controller.updater
    }

    var automaticallyChecksForUpdates: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    /// Starts Sparkle's updater and forces the launch check when the viewer
    /// has automatic checks enabled. Sparkle handles the scheduled checks and
    /// presents any available update through its standard user driver.
    func start() {
        guard !hasStarted, !Self.isRunningTests else { return }
        hasStarted = true
        controller.startUpdater()
        if updater.automaticallyChecksForUpdates {
            updater.checkForUpdatesInBackground()
        }
    }

    /// Unit and integration tests run inside the app host; they must not start
    /// Sparkle or contact the update feed.
    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }
}

/// The native Astrid ▸ Check for Updates… menu item, disabled while Sparkle
/// has a check or update session in progress.
struct CheckForUpdatesMenuItem: View {
    @StateObject private var model: CheckForUpdatesModel
    private let updates: AppUpdates

    init(updates: AppUpdates) {
        self.updates = updates
        _model = StateObject(wrappedValue: CheckForUpdatesModel(updater: updates.updater))
    }

    var body: some View {
        Button(L10n.string("Check for Updates…")) {
            updates.checkForUpdates()
        }
        .disabled(!model.canCheckForUpdates)
    }
}

@MainActor
private final class CheckForUpdatesModel: ObservableObject {
    @Published var canCheckForUpdates: Bool

    init(updater: SPUUpdater) {
        canCheckForUpdates = updater.canCheckForUpdates
        updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }
}

extension WebSessionController {
    /// `updates.getAutomaticChecks` / `updates.setAutomaticChecks`: reads and
    /// writes Sparkle's own `automaticallyChecksForUpdates` preference, which
    /// Sparkle persists in this Mac's user defaults.
    func handleUpdatesCommand(_ command: String, _ payload: [String: WebJSON]?) throws -> WebJSON? {
        guard let updates else {
            throw WebBridgeError(.internalError, "Updates are unavailable")
        }
        switch command {
        case WebBridgeCommands.updatesGetAutomaticChecks:
            _ = try Self.validateObject(payload, allowed: [])
        case WebBridgeCommands.updatesSetAutomaticChecks:
            let fields = try Self.requireObject(payload, allowed: ["enabled"])
            updates.automaticallyChecksForUpdates = try Self.boolField(fields, "enabled")
        default:
            return nil
        }
        return try WebJSON.encode(
            WebEnabledPreference(enabled: updates.automaticallyChecksForUpdates))
    }
}
