//
//  AppURLNotification.swift
//  Astrid
//

import AppKit
import Foundation

/// Posted on the main actor when the system opens Astrid for a URL: the
/// redirect a native sign-in comes back on.
///
/// The scheme, `org.siloserver.silo`, is the Silo server's own and is shared
/// with the official Silo app, so the request does not always reach Astrid.
/// The sign-in reports that honestly rather than waiting forever.
extension Notification.Name {
    static let astridOpenedURL = Notification.Name("lewislarsen.Astrid.openedURL")
}

/// Whether macOS already knows this build for the URL schemes it declares.
enum AppURLRegistration {
    /// True when LaunchServices names a handler for every scheme in the
    /// bundle's `CFBundleURLTypes`. False on the first launch of a new build,
    /// before the system has registered it.
    static func isRegistered() -> Bool {
        let schemes = (Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        guard !schemes.isEmpty else { return true }
        let workspace = NSWorkspace.shared
        return schemes.allSatisfy { workspace.urlForApplication(toOpen: URL(string: "\($0)://probe")!) != nil }
    }
}

/// Whether macOS actually hands the app the sign-in redirect.
///
/// Being brought to the front is not proof: the system focuses an app before
/// it decides who receives the URL, and another registered app can receive it
/// instead. These flags say what *this* build observed, so a screen that
/// keeps waiting can be told apart from a redirect that went elsewhere.
enum SignInDeliveryDiagnostics {
    /// This app is running for the first time, so nothing is registered for
    /// its URL types yet.
    @MainActor static var isFirstLaunchOnThisMac = false
    /// A URL reached `application(_:open:)` since launch.
    @MainActor static var didReceiveOpenedURL = false
}
