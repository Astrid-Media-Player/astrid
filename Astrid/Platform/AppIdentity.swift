//
//  AppIdentity.swift
//  Astrid
//

import Foundation

/// Tells the released app apart from development and test builds.
///
/// The bundle identifier already gives each build its own sandbox container,
/// which holds the database, preferences, caches and default downloads. This
/// covers what lives outside the container: the login keychain and the
/// person's Downloads folder.
nonisolated struct AppIdentity: Equatable, Sendable {
    /// The released app's identifier. Everything else is a development build.
    static let productionBundleIdentifier = "lewislarsen.Astrid"

    static let current = AppIdentity(bundleIdentifier: Bundle.main.bundleIdentifier)

    let bundleIdentifier: String?

    var isProduction: Bool {
        bundleIdentifier == Self.productionBundleIdentifier
    }

    /// The Keychain service sessions are stored under. The released app keeps
    /// its original name, so existing sign-ins survive.
    var credentialService: String {
        let service = "Astrid.Silo.Sessions"
        return isProduction ? service : "\(service).\(bundleIdentifier ?? "unidentified")"
    }
}
