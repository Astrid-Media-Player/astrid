//
//  SystemBrowser.swift
//  Astrid
//

import AppKit

/// The system browser, as the sign-in needs it.
///
/// The contract requires the authorization step to happen in the browser the
/// person can see and control: credentials are typed there and never pass
/// through Astrid. A browser that refuses to open is reported, not worked
/// around.
enum SystemBrowser {
    /// Opens `url` in the person's default browser and returns once it has been
    /// handed over.
    @MainActor
    static func open(_ url: URL) async throws {
        guard await NSWorkspace.shared.open(url) else { throw OpenFailure.refused }
    }

    /// Opens `url` without waiting for the result, for a step whose outcome
    /// stops mattering once the local session is gone, such as the provider's
    /// end-session page after signing out.
    @MainActor
    static func openDetached(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    enum OpenFailure: Error, Equatable, Sendable {
        /// macOS did not hand the URL to a browser.
        case refused
    }
}
