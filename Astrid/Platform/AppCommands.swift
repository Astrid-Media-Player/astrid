//
//  AppCommands.swift
//  Astrid
//
//  The menu bar and Dock commands that act on the hosted interface (Settings,
//  Search, Switch Profile, Sign Out) and the restart action.
//

import AppKit
import Foundation

/// Commands chosen from the native macOS menu bar for the hosted interface.
enum AppCommand: String, Sendable {
    /// Open the Settings sheet.
    case settings
    case search
    case favorites
    case downloads
    /// Leave the page a title, person or search opened.
    case back
    /// Return to the profile picker so another profile can watch.
    case switchProfile
    /// Sign the account out (confirmed by the interface first).
    case signOut

    /// Whether the interface can act on the command where it is now.
    func isAvailable(at stage: WebAppStateSnapshot.Stage, serverIsReachable: Bool) -> Bool {
        switch self {
        // Downloads on this Mac open without the server.
        case .settings, .downloads, .back: stage == .home
        case .signOut: stage == .home || stage == .profilePicker
        case .search, .favorites, .switchProfile: stage == .home && serverIsReachable
        }
    }
}

extension WebSessionController {
    func accepts(_ command: AppCommand) -> Bool {
        guard command.isAvailable(at: currentStage, serverIsReachable: !isServerUnavailable) else { return false }
        return command != .back || canGoBack || playback.mode == .full
    }

    /// Runs a command the menu bar or the Dock offers. The interface answers it
    /// under the full player, so the player collapses first.
    func perform(_ command: AppCommand) {
        guard accepts(command) else { return }
        let coversThePage = playback.mode == .full
        playback.minimise()
        // Leaving the full player is the step back. The page under it stays.
        if command == .back, coversThePage { return }
        emitEvent(WebBridgeEvents.command, WebAppCommandPayload(command: command.rawValue))
    }
}

@MainActor
enum AppRestart {
    /// Relaunches Astrid as a fresh process.
    ///
    /// A relaunched copy starts once this one is a moment away from exiting, so
    /// the new process never races the old one for the single window or its
    /// local data. If the relaunch request fails, the app is left running
    /// rather than quitting with nothing to replace it.
    static func restart() {
        let bundleURL = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }
}
