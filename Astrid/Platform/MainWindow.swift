//
//  MainWindow.swift
//  Astrid
//

import AppKit
import SwiftUI
import UserNotifications

/// Astrid's app delegate: the main window's behaviour, and the URLs the system
/// opens Astrid for.
///
/// The delegate is the earliest reliable place to reach the window, so it puts
/// the window back where it was left. The first launch fills the screen's
/// available area.
///
/// Full screen is available to the window: the player offers it (and hides its
/// toolbar while the controls are hidden), as the official macOS client does.
///
/// One delegate covers both, because AppKit honours only the first adaptor.
@MainActor
final class MainWindowDelegate: NSObject, NSApplicationDelegate {
    weak var dockController: WebSessionController?
    weak var dockWindow: NSWindow?
    let updates = AppUpdates()
    private var closeObserver: NSObjectProtocol?

    /// The redirect a native sign-in comes back on, from the system browser.
    func application(_ application: NSApplication, open urls: [URL]) {
        SignInDeliveryDiagnostics.didReceiveOpenedURL = true
        for url in urls {
            NotificationCenter.default.post(name: .astridOpenedURL, object: url)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.isRunningAstridTests {
            // No Dock icon or menu bar, so nobody can quit a test run by hand.
            NSApp.setActivationPolicy(.accessory)
        }
        // macOS registers an app's URL types when it launches it, so the first
        // launch on a machine cannot receive the redirect. Checked before the
        // app reports that it is running.
        SignInDeliveryDiagnostics.isFirstLaunchOnThisMac = !AppURLRegistration.isRegistered()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let waiting = PlaybackTermination.shared.deferQuit {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return waiting ? .terminateLater : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let dockWindow { Self.saveFrame(of: dockWindow) }
        dockController?.prepareForTermination()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.start()
        // Hosted tests have no main window, and theirs must not be zoomed.
        guard !ProcessInfo.processInfo.isRunningAstridTests else { return }
        UNUserNotificationCenter.current().delegate = self
        // The window exists a moment after the app finishes launching. Poll
        // briefly rather than racing SwiftUI's own window setup.
        DispatchQueue.main.async { [weak self] in
            self?.pollForMainWindow(attemptsLeft: 200)
        }
    }

    /// Waits for the main window, then applies the rules to it once.
    ///
    /// The wait is bounded, so a launch that never presents a titled window
    /// does not keep a timer alive forever.
    private func pollForMainWindow(attemptsLeft: Int) {
        guard attemptsLeft > 0 else { return }
        if applyWindowRules() { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.pollForMainWindow(attemptsLeft: attemptsLeft - 1)
        }
    }

    @discardableResult
    private func applyWindowRules() -> Bool {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else {
            return false
        }
        dockWindow = window
        Self.applyChrome(to: window)
        // Full screen is entered only when the viewer asks for it.
        if !Self.restoreFrame(of: window) { window.zoom(nil) }
        // Closing the window quits, and it is gone before the app terminates.
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                if let window { Self.saveFrame(of: window) }
            }
        }
        return true
    }

    static let frameName = "Astrid.main"

    /// Moves the window to its saved place, which AppKit keeps on a screen that
    /// is still attached. False when nothing was saved.
    static func restoreFrame(of window: NSWindow, named name: String = frameName) -> Bool {
        window.setFrameUsingName(name)
    }

    /// The full-screen frame is not a place to come back to, so the last
    /// windowed one is kept.
    static func saveFrame(of window: NSWindow, named name: String = frameName) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        window.saveFrame(usingName: name)
    }

    /// Applies Astrid's window chrome rules, independently of the screen state
    /// the window is zoomed into.
    static func applyChrome(to window: NSWindow) {
        // Ensure the window may enter full screen; the player's full-screen
        // button and F key use the window's own `toggleFullScreen`.
        window.collectionBehavior.remove(.fullScreenNone)
        window.collectionBehavior.insert(.fullScreenPrimary)
        // The interface runs to the top edge of the window; the default title
        // bar's hairline separator would otherwise draw a stray line across it.
        window.titlebarSeparatorStyle = .none
    }
}
