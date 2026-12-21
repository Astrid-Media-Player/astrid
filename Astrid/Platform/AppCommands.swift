//
//  AppCommands.swift
//  Astrid
//
//  The application-menu commands that act on the hosted interface (Settings,
//  Switch Profile, Sign Out) and the restart action.
//
//  The menu lives in SwiftUI; the hosted React interface lives in the window's
//  `WKWebView`, reachable only through the session controller. Each menu
//  command therefore posts a notification on the main actor that the session
//  controller observes and forwards to the frontend as a typed bridge event.
//

import AppKit
import Foundation

/// Commands chosen from the native macOS menu bar for the hosted interface.
enum AppCommand: String, Sendable {
    /// Open the Settings sheet.
    case settings
    case search
    case favorites
    /// Return to the profile picker so another profile can watch.
    case switchProfile
    /// Sign the account out (confirmed by the interface first).
    case signOut
}

extension Notification.Name {
    /// Posted on the main actor (object: the `AppCommand` raw value) when a
    /// menu command must reach the hosted interface.
    static let astridAppCommand = Notification.Name("lewislarsen.Astrid.appCommand")
}

@MainActor
enum AppMenuDispatch {
    /// Posts a menu command for the hosted interface.
    static func post(_ command: AppCommand) {
        NotificationCenter.default.post(name: .astridAppCommand, object: command.rawValue)
    }

    /// The command carried by a notification, when it is one.
    static func command(from notification: Notification) -> AppCommand? {
        guard let raw = notification.object as? String else { return nil }
        return AppCommand(rawValue: raw)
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
