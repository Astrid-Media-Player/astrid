//
//  MainWindow.swift
//  Astrid
//

import AppKit
import SwiftUI

/// Astrid's app delegate: the main window's behaviour, and the URLs the system
/// opens Astrid for.
///
/// The delegate is the earliest reliable place to reach the window, so the
/// window opens zoomed to fill the screen's available area.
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
        dockController?.prepareForTermination()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.start()
        // Hosted tests have no main window, and theirs must not be zoomed.
        guard !ProcessInfo.processInfo.isRunningAstridTests else { return }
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
        // `zoom(_:)` fills the screen's visible area at launch; full screen is
        // entered only when the viewer asks for it.
        window.zoom(nil)
        return true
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
